require_relative '../support/listener_helper'
require_relative '../support/proxy_helper'
require_relative '../support/async_helper'

describe RSMP::Site do
  include ListenerHelper

  include ProxyHelper

  let(:collect_timeout) { 5 }

  let(:ip) { '127.0.0.1' }
  let(:port) { listener_port }
  let(:site_settings) do
    {
      'site_id' => 'RN+SI0001',
      'supervisors' => [
        { 'ip' => ip, 'port' => port }
      ]
    }
  end

  let(:log_settings) do
    {
      'active' => false,
      'watchdogs' => true,
      'acknowledgements' => true
    }
  end

  with '#initialize' do
    it 'accepts no options' do
      expect { subject.new({}) }.not.to raise_exception
    end

    it 'accepts options' do
      expect do
        subject.new(
          site_settings: site_settings,
          log_settings: log_settings
        )
      end.not.to raise_exception
    end

    it 'accepts the historical two-part Core 3.2 version' do
      settings = site_settings.merge('core_version' => '3.2')

      site = subject.new(site_settings: settings, log_settings: log_settings)

      expect(site.site_settings['core_version']).to be == '3.2'
    end

    it 'rejects an ambiguous two-part Core 3.1 version' do
      settings = site_settings.merge('core_version' => '3.1')

      expect do
        subject.new(site_settings: settings, log_settings: log_settings)
      end.to raise_exception(RSMP::ConfigurationError, message: be(:include?, 'Unknown core version: 3.1'))
    end
  end

  with '#connect_to_supervisor' do
    it 'registers the outbound proxy under the supplied task' do
      site = subject.new(site_settings: { 'supervisors' => [] }, log_settings: log_settings)
      TCPServer.open('127.0.0.1', 0) do |listener|
        endpoint = { 'ip' => '127.0.0.1', 'port' => listener.local_address.ip_port }
        expect { site.connect_to_supervisor(nil, endpoint) }.to raise_exception(ArgumentError)
        expect(site.proxies).to be(:empty?)
        Sync do |task|
          proxy = site.connect_to_supervisor(task, endpoint)
          expect(site.find_supervisor(endpoint['ip'], port: endpoint['port'])).to be_equal(proxy)
          expect(proxy.task.parent).to be_equal(task)
        ensure
          proxy&.stop
        end
      end
    end
  end

  with 'connection handshake' do
    it 'completes' do
      site = subject.new(
        site_settings: site_settings,
        log_settings: log_settings
      )

      with_async_context(context: lambda {
        # acts as a supervisor by listening for connections
        # and exchanging RSMP handshake
        listener.accept do |socket, _address|
          stream = IO::Stream::Buffered.new(socket)
          protocol = RSMP::Protocol.new(stream)

          # read version
          message = JSON.parse protocol.read_line
          core_versions = RSMP::Schema.core_versions
          core_version_strings = core_versions.flat_map do |version|
            version == '3.2.0' ? ['3.2.0', '3.2'] : [version]
          end
          core_versions_array = core_version_strings.map { |version| { 'vers' => version } }
          sxl_version = site.sxl_version
          expect(message['mType']).to be == 'rSMsg'
          expect(message['type']).to be == 'Version'
          expect(message['step']).to be == 'Request'
          expect(message['siteId']).to be == [{ 'sId' => 'RN+SI0001' }]
          expect(message['RSMP']).to be == core_versions_array
          expect(message['SXL']).to be == sxl_version
          expect(message['SXLS']).to be == [{ 'name' => 'tlc', 'version' => sxl_version }]

          # send version ack
          protocol.write_lines JSON.generate('mType' => 'rSMsg', 'type' => 'MessageAck', 'oMId' => message['mId'])

          # write version response
          protocol.write_lines({
            'mType' => 'rSMsg',
            'type' => 'Version',
            'step' => 'Response',
            'RSMP' => [{ 'vers' => core_versions.last }],
            'supervisorId' => 'SUPERVISOR',
            'SXLS' => [{ 'name' => 'tlc', 'status' => 'ok', 'version' => sxl_version }],
            'useAlarms' => true,
            'mId' => '51931724-b143-45a3-aa43-171f79ebb337'
          }.to_json)

          # read version ack
          message = JSON.parse protocol.read_line
          expect(message['mType']).to be == 'rSMsg'
          expect(message['type']).to be == 'MessageAck'
          expect(message['mId']).to be_nil

          # read watchdog
          message = JSON.parse protocol.read_line
          expect(message['mType']).to be == 'rSMsg'
          expect(message['type']).to be == 'Watchdog'

          # send watchdog ack
          protocol.write_lines %({"mType":"rSMsg","type":"MessageAck","oMId":"#{message['mId']}"})

          # send watchdog
          protocol.write_lines %({"mType":"rSMsg","type":"Watchdog","wTs":"2022-09-08T13:10:24.695Z","mId":"439e5748-0662-4ab2-a0d7-80fc680f04f5"})

          # read watchdog ack
          message = JSON.parse protocol.read_line
          expect(message['mType']).to be == 'rSMsg'
          expect(message['type']).to be == 'MessageAck'

          # read component list
          message = JSON.parse protocol.read_line
          expect(message['mType']).to be == 'rSMsg'
          expect(message['type']).to be == 'ComponentList'
          expect(message['components']).to be == [{ 'id' => 'C1', 'type' => 'main', 'name' => 'C1' }]

          # send component list ack
          protocol.write_lines JSON.generate('mType' => 'rSMsg', 'type' => 'MessageAck', 'oMId' => message['mId'])
          status = JSON.parse protocol.read_line
          expect(status['type']).to be == 'AggregatedStatus'
          protocol.write_lines JSON.generate('mType' => 'rSMsg', 'type' => 'MessageAck', 'oMId' => status['mId'])
        end
      }) do |_task|
        site.start
        proxy = site.wait_for_supervisor! :any, timeout: collect_timeout
        expect(proxy).to be_a(RSMP::SupervisorProxy)
        proxy.wait_for_state!(:ready, timeout: collect_timeout)
      end
    end
  end

  with '#send_alarm' do
    it 'keeps typed return values and pending acknowledgements independent across legacy SXLs' do
      site = build_site(core_version: '3.2.2', 'sxls' => { 'tlc' => '1.2.1' })
      peers = %w[1.0.7 1.2.1].map do |version|
        build_supervisor_proxy(site, core_version: '3.2.2', accepted_sxls: [{ 'name' => 'tlc', 'version' => version }])
      end
      site.proxies.concat(peers)
      state = site.main.get_alarm_state('A0301', rvs: [{ 'n' => 'manual', 'v' => true }])
      alarm = RSMP::AlarmIssue.new(state.to_hash)
      site.send_alarm(alarm)
      sent = peers.map do |peer|
        frame = messages(peer).last
        expect(frame.dig('rvs', 0, 'v')).to be == 'True'
        peer.find_original_for_message(RSMP::MessageAck.new('oMId' => frame.fetch('mId')))
      end
      expect(sent.map(&:m_id).uniq.size).to be == 2
      expect(sent.first.json).to be == JSON.generate(messages(peers.first).last)
      sent.last.attributes['rvs'].first['v'] = 'False'
      expect(sent.first.attributes.dig('rvs', 0, 'v')).to be == 'True'
      expect(alarm.attributes.dig('rvs', 0, 'v')).to be == true
      expect(alarm.json).to be_nil
    end

    it 'does not send unsolicited alarms to supervisors that opted out' do
      site = subject.new(
        site_settings: site_settings,
        log_settings: log_settings
      )
      sent = []
      proxy = Object.new
      proxy.define_singleton_method(:ready?) { true }
      proxy.define_singleton_method(:use_alarms?) { false }
      proxy.define_singleton_method(:send_message) { |message| sent << message }
      site.instance_variable_set(:@proxies, [proxy])

      site.send_alarm RSMP::AlarmIssue.new

      expect(sent).to be == []
    end
  end

  with 'message buffering with multiple supervisors' do
    def build_buffering_site
      subject.new(
        site_settings: {
          'site_id' => 'TLC001',
          'supervisors' => [],
          'sxls' => { 'tlc' => '1.2.1' },
          'message_buffer' => {
            'max_messages' => 10_000,
            'statuses' => true
          }
        },
        log_settings: { 'active' => false }
      )
    end

    def build_site_supervisor_proxy(site, port:, state:, protocol: nil)
      build_supervisor_proxy(site, core_version: '3.2.2', port: port, state: state, protocol: protocol,
                                   version_determined: false,
                                   accepted_sxls: [{ 'name' => 'tlc', 'version' => '1.2.1' }])
    end

    it 'sends aggregated status to connected supervisors and buffers it for disconnected supervisors' do
      site = build_buffering_site
      protocol = ProxyHelper::CapturingProtocol.new
      connected = build_site_supervisor_proxy(site, port: 12_345, state: :connected, protocol: protocol)
      disconnected = build_site_supervisor_proxy(site, port: 12_346, state: :disconnected)
      site.instance_variable_set(:@proxies, [connected, disconnected])
      component = RSMP::Component.new(node: site, id: 'C1', grouped: true)

      site.aggregated_status_changed component

      sent = JSON.parse(protocol.lines.first)
      expect(sent['type']).to be == 'AggregatedStatus'
      expect(connected.message_buffer).to be == []
      expect(disconnected.message_buffer.size).to be == 1
      expect(disconnected.message_buffer.first).to be_a(RSMP::AggregatedStatus)
    end

    it 'sends alarms to connected supervisors and buffers them for disconnected supervisors' do
      site = build_buffering_site
      protocol = ProxyHelper::CapturingProtocol.new
      connected = build_site_supervisor_proxy(site, port: 12_345, state: :connected, protocol: protocol)
      disconnected = build_site_supervisor_proxy(site, port: 12_346, state: :disconnected)
      site.instance_variable_set(:@proxies, [connected, disconnected])
      alarm = RSMP::AlarmIssue.new(
        'cId' => 'C1',
        'aCId' => 'A0001',
        'xACId' => '',
        'xNACId' => '',
        'aSp' => 'Issue',
        'aTs' => '2024-01-01T10:00:00.000Z',
        'ack' => 'notAcknowledged',
        'sS' => 'notSuspended',
        'aS' => 'Active',
        'cat' => 'D',
        'pri' => '2',
        'rvs' => []
      )

      site.send_alarm alarm

      sent = JSON.parse(protocol.lines.first)
      expect(sent['type']).to be == 'Alarm'
      expect(sent['aCId']).to be == 'A0001'
      expect(connected.message_buffer).to be == []
      expect(disconnected.message_buffer.size).to be == 1
      expect(disconnected.message_buffer.first).to be_a(RSMP::AlarmIssue)
    end
  end

  with '#tick_status_subscriptions' do
    it 'ticks supervisor proxies even when they are not ready' do
      site = subject.new(
        site_settings: site_settings,
        log_settings: log_settings
      )
      now = Time.now
      ticks = []
      proxy = Object.new
      proxy.define_singleton_method(:status_update_timer) { |time| ticks << time }
      site.instance_variable_set(:@proxies, [proxy])

      site.tick_status_subscriptions now

      expect(ticks).to be == [now]
    end
  end

  with 'Core 3.3.0 alarm exchange' do
    let(:core_version) { '3.3.0' }
    let(:site) do
      build_site(core_version: core_version, 'sxls' => { 'tlc' => '1.3.0' },
                 'components' => { 'device' => { 'a' => {}, 'b' => {} } })
    end

    it 'gives independent alarm broadcasts distinct IDs and keeps the original unchanged' do
      first = build_supervisor_proxy(site, core_version: core_version).tap(&:build_sxl_interfaces)
      second = build_supervisor_proxy(site, core_version: core_version).tap(&:build_sxl_interfaces)
      site.instance_variable_set(:@proxies, [first, second])
      state = site.components['a'].get_alarm_state('A0001')
      state.activate
      alarm = RSMP::AlarmIssue.new(state.to_hash)
      original = JSON.generate(alarm.attributes)
      site.send_alarm(alarm)
      expect(messages(first).last['mId']).not.to be == messages(second).last['mId']
      expect(JSON.generate(alarm.attributes)).to be == original
    end

    it 'synchronizes inactive alarm states and skips an identical buffered event' do
      proxy = build_supervisor_proxy(site, core_version: core_version).tap(&:build_sxl_interfaces)
      state = site.components['a'].get_alarm_state('A0001')
      state.activate
      state.deactivate
      alarm = RSMP::AlarmIssue.new(state.to_hash)
      proxy.message_buffer << alarm
      proxy.instance_variable_set(:@initial_alarm_events, [])
      proxy.send_active_alarms
      proxy.flush_message_buffer
      expect(messages(proxy).size).to be == 1
      expect(messages(proxy).first['aS']).to be == 'inActive'
      expect(proxy.message_buffer).to be == []
    end

    it 'blocks every alarm specialization in both directions when useAlarms is false' do
      proxy = build_supervisor_proxy(site, core_version: core_version).tap(&:build_sxl_interfaces)
      proxy.instance_variable_set(:@use_alarms, false)
      %w[Issue Request Acknowledge Suspend Resume].each do |specialization|
        alarm = RSMP::Alarm.new('aSp' => specialization, 'aCId' => 'A0001', 'cId' => 'a')
        expect(proxy.send_message(alarm, validate: false).failure?).to be == true
        result = proxy.process_packet(JSON.generate(alarm.attributes))
        expect(result.failure?).to be == true
        expect(messages(proxy).last['type']).to be == 'MessageNotAck'
      end
      proxy.instance_variable_set(:@core_version, '3.2.2')
      expect(proxy.use_alarms?).to be == true
    end
  end
end
