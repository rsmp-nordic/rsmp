require_relative '../support/proxy_helper'
require_relative '../support/async_helper'

describe 'Connecting' do
  let(:config) do
    {
      timeout: 1,
      ip: 'localhost',
      port: 13_111,
      site_id: 'RN+SI0001',
      site_settings: {
        'site_id' => 'RN+SI0001',
        'intervals' => { 'reconnect' => 0.02 },
        'supervisors' => [
          { 'ip' => 'localhost', 'port' => 13_111 }
        ]
      },
      supervisor_settings: {
        'port' => 13_111,
        'default' => { 'sxls' => { 'tlc' => RSMP::Schema.latest_version(:tlc) } }
      },
      log_settings: { 'active' => false }
    }
  end

  let(:site) do
    RSMP::Site.new(
      site_settings: config[:site_settings],
      log_settings: config[:log_settings]
    )
  end

  let(:supervisor) do
    RSMP::Supervisor.new(
      supervisor_settings: config[:supervisor_settings],
      log_settings: config[:log_settings]
    )
  end

  it 'works when the supervisor is started first' do
    expect(supervisor.proxies.size).to be == 0
    expect(site.proxies.size).to be == 1
    expect(site.proxies.first.state).to be == :disconnected

    with_async_context(context: lambda {
      supervisor.start
      supervisor.ready_condition.wait
      site.start
    }) do |_task|
      site_proxy = supervisor.wait_for_site! config[:site_id], timeout: config[:timeout]
      supervisor_proxy = site.wait_for_supervisor! config[:ip], timeout: config[:timeout]

      expect(site_proxy).to be_a(RSMP::SiteProxy)
      expect(supervisor_proxy).to be_a(RSMP::SupervisorProxy)

      expect(supervisor.proxies.size).to be == 1
      expect(site.proxies.size).to be == 1

      site_proxy.wait_for_state! :ready, timeout: config[:timeout]
      supervisor_proxy.wait_for_state! :ready, timeout: config[:timeout]

      expect(site_proxy.state).to be == :ready
      expect(supervisor_proxy.state).to be == :ready
    end
  end

  it 'works when the site is started first' do
    expect(supervisor.proxies.size).to be == 0
    expect(site.proxies.size).to be == 1
    expect(site.proxies.first.state).to be == :disconnected

    with_async_context(context: lambda {
      site.start
      supervisor.start
      supervisor.ready_condition.wait
    }) do |_task|
      site_proxy = supervisor.wait_for_site! config[:site_id], timeout: config[:timeout]
      supervisor_proxy = site.wait_for_supervisor! config[:ip], timeout: config[:timeout]

      expect(supervisor.proxies.size).to be == 1
      expect(site.proxies.size).to be == 1

      expect(site_proxy).to be_a(RSMP::SiteProxy)
      expect(supervisor_proxy).to be_a(RSMP::SupervisorProxy)

      site_proxy.wait_for_state! :ready, timeout: config[:timeout]
      supervisor_proxy.wait_for_state! :ready, timeout: config[:timeout]

      expect(site_proxy.state).to be == :ready
      expect(supervisor_proxy.state).to be == :ready
    end
  end

  it 'preserves two-part Core strings throughout a legacy connection' do
    config[:site_settings]['core_version'] = '3.2'
    config[:site_settings]['sxls'] = { 'tlc' => '1.2.0' }
    config[:supervisor_settings]['default']['core_version'] = '3.2'
    config[:supervisor_settings]['default']['sxls'] = { 'tlc' => '1.2.0' }

    with_async_context(context: lambda {
      supervisor.start
      supervisor.ready_condition.wait
      site.start
    }) do |_task|
      site_proxy = supervisor.wait_for_site! config[:site_id], timeout: config[:timeout]
      supervisor_proxy = site.wait_for_supervisor! config[:ip], timeout: config[:timeout]

      site_proxy.wait_for_state! :ready, timeout: config[:timeout]
      supervisor_proxy.wait_for_state! :ready, timeout: config[:timeout]

      expect(site_proxy.core_version).to be == '3.2.0'
      expect(supervisor_proxy.core_version).to be == '3.2.0'
      expect(site_proxy.core_version_string).to be == '3.2'
      expect(supervisor_proxy.core_version_string).to be == '3.2'
      expect(site_proxy.sxl_version).to be == '1.2.0'
      expect(supervisor_proxy.sxl_version).to be == '1.2.0'
    end
  end

  it 'reconnects using a hinted SXL and retains it on ordinary reconnects' do
    config[:site_settings]['core_version'] = '3.2.2'
    config[:site_settings]['sxls'] = { 'tlc' => ['1.2.1', '1.0.15'] }
    config[:site_settings]['intervals'] = { 'reconnect' => 0.01 }
    config[:supervisor_settings]['default']['core_version'] = '3.2.2'
    config[:supervisor_settings]['default']['sxls'] = { 'tlc' => '1.0.15' }

    with_async_context(context: lambda {
      supervisor.start
      supervisor.ready_condition.wait
      site.start
    }) do |task|
      connection = site.proxies.first
      task.with_timeout(config[:timeout]) { task.sleep(0.001) until connection.ready? }
      expect(connection.session_id).to be == 2
      expect(connection.sxl_version).to be == '1.0.15'
      expect(connection.schemas[:tlc]).to be == '1.0.15'
      expect(supervisor.proxies.first.sxl_version).to be == '1.0.15'
      expect(site.sxl_version).to be == '1.2.1'

      connection.disconnect
      task.with_timeout(config[:timeout]) { task.sleep(0.001) until connection.ready? }
      expect(connection.session_id).to be == 3
      expect(connection.schemas[:tlc]).to be == '1.0.15'
    end
  end

  def start_reconnecting_site
    config[:supervisor_settings]['default']['sxls'] = { 'tlc' => '1.2.1' }
    config[:site_settings]['core_version'] = '3.2.2'
    config[:site_settings]['intervals'] = { 'reconnect' => 0.01 }
    supervisor.start
    supervisor.ready_condition.wait
    site.start
  end

  it 'completes the mandatory handshake with periodic watchdogs and retries disabled' do
    settings = { 'core_version' => '3.2.2', 'sxls' => { 'tlc' => '1.2.1' },
                 'intervals' => { 'watchdog' => false, 'reconnect' => false } }
    config[:site_settings].merge!(settings)
    config[:supervisor_settings]['default'].merge!(settings)
    supervisor.start
    supervisor.ready_condition.wait
    site.start
    connection = site.proxies.first
    connection.wait_for_state!(:ready, timeout: 1)
    remote = supervisor.wait_for_site!(config[:site_id], timeout: 1)
    remote.wait_for_state!(:ready, timeout: 1)
    remote.disconnect!
    Async::Task.current.with_timeout(1) { connection.wait }
    expect(connection.disconnected?).to be == true
    expect(connection.session_id).to be == 1
  ensure
    site.stop
    supervisor.stop
  end

  it 'starts the same client site again after stopping and after a requested restart' do
    supervisor.start
    supervisor.ready_condition.wait
    %i[stop restart restart].each_with_index do |action, index|
      waiting = Async { site.wait_for_supervisor!(config[:ip], timeout: 1) }
      run = site.start
      peer = supervisor.wait_for_site!(config[:site_id], timeout: 1)
      peer.wait_for_state!(:ready, timeout: 1)
      connection = waiting.wait
      connection.wait_for_state!(:ready, timeout: 1)
      expect(site.proxies.size).to be == 1
      expect(peer.session_id).to be == index + 1
      if action == :stop
        site.stop
        expect(run.cancelled?).to be == true
      else
        site.restart
        expect(run.wait.value!.reason).to be == :restart
      end
      supervisor.wait_for_site_disconnect!(config[:site_id], timeout: 1)
    end
  ensure
    site.stop
    supervisor.stop
  end

  it 'wakes supervisor waiters when a site connects and disconnects' do
    id = config[:site_id]
    expect(supervisor.wait_for_site_disconnect!(id, timeout: 0)).to be == true
    supervisor.start
    supervisor.ready_condition.wait
    connected = Async { supervisor.wait_for_site!(id, timeout: 1) }
    site.start
    proxy = connected.wait
    proxy.wait_for_state!(:ready, timeout: 1)
    expect(supervisor.site_connected?(id)).to be == true
    disconnected = Async { supervisor.wait_for_site_disconnect!(id, timeout: 1) }
    site.stop
    expect(disconnected.wait).to be == true
    expect(supervisor.find_site(:any)).to be_nil
    expect(supervisor.site_connected?(id)).to be == false
    expect(supervisor.wait_for_site_disconnect!(:any, timeout: 0)).to be == true
  ensure
    site.stop
    supervisor.stop
  end

  it 'applies the site limit to live connections, including returning sites' do
    config[:supervisor_settings]['max_sites'] = 1
    first_id = config[:site_id]
    other_id = 'RN+SI0002'
    other = RSMP::Site.new(site_settings: config[:site_settings].merge('site_id' => other_id),
                           log_settings: config[:log_settings])
    returning = RSMP::Site.new(site_settings: config[:site_settings], log_settings: config[:log_settings])
    supervisor.start
    supervisor.ready_condition.wait
    site.start
    first = supervisor.wait_for_site!(first_id, timeout: 1)
    first.wait_for_state!(:ready, timeout: 1)
    site.stop
    supervisor.wait_for_site_disconnect!(first_id, timeout: 1)

    other.start
    supervisor.wait_for_site!(other_id, timeout: 1).wait_for_state!(:ready, timeout: 1)
    rejected = Async::Promise.new
    receiver = Object.new
    receiver.define_singleton_method(:receive_event) do |event|
      rejected.resolve(event) if event.type == :connection_rejected
    end
    supervisor.add_event_receiver(receiver)
    returning.start
    expect(rejected.wait(timeout: 1).failure.message).to be == 'maximum of 1 sites already connected'
    expect(supervisor.find_site(first_id)).to be_nil
    other.stop
    expect(supervisor.wait_for_site!(first_id, timeout: 2)).to be == first
    first.wait_for_state!(:ready, timeout: 1)
    expect(first.session_id).to be == 2
  ensure
    returning&.stop
    other&.stop
    site.stop
    supervisor.stop
  end

  def with_connected_site
    with_async_context(context: method(:start_reconnecting_site)) do |task|
      connection = site.proxies.first
      connection.wait_for_state!(:ready, timeout: config[:timeout])
      peer = supervisor.proxies.first
      peer.wait_for_state!(:ready, timeout: config[:timeout])
      yield(connection, peer, task)
    end
  end

  it 'keeps established sessions open beyond their readiness deadline' do
    config[:site_settings]['timeouts'] = { 'ready' => 0.3 }
    config[:supervisor_settings]['default']['timeouts'] = { 'ready' => 0.3 }
    with_connected_site do |connection, peer, task|
      sessions = [connection.session_id, peer.session_id]
      task.sleep(0.35)
      expect(connection.ready?).to be == true
      expect(peer.ready?).to be == true
      expect([connection.session_id, peer.session_id]).to be == sessions
    end
  end

  it 'reconnects after a socket write fails while acknowledging a message' do
    with_connected_site do |connection, peer, task|
      session = connection.session_id
      ended = []
      receiver = Object.new
      receiver.define_singleton_method(:receive_event) { |event| ended << event if event.type == :connection_ended }
      site.add_event_receiver(receiver)

      # Break the write side just as the site replies, before its reader can observe EOF.
      socket = connection.instance_variable_get(:@socket)
      connection.instance_variable_get(:@protocol).define_singleton_method(:write_lines) do |line|
        socket.shutdown(Socket::SHUT_WR)
        super(line)
      end
      peer.send_watchdog

      task.with_timeout(config[:timeout]) { task.sleep(0.001) until connection.session_id > session && connection.ready? }
      expect(ended.map(&:session_id)).to be == [session]
      expect(ended.first.context[:reason]).to be == :transport_failure
      expect(ended.first.failure.context[:message]).to be_a(RSMP::MessageAck)
      expect(ended.first.failure.cause).to be_a(SystemCallError)

      message = RSMP::Watchdog.new('wTs' => connection.clock.to_s)
      collector = RSMP::AckCollector.new(connection, m_id: message.m_id, timeout: config[:timeout])
      expect(connection.send_message_and_collect(message, collector).success?).to be == true
    end
  end

  it 'ends the session on an outbound write error while the reader is waiting' do
    with_connected_site do |connection, _peer, _task|
      session = connection.session_id
      connection.instance_variable_get(:@protocol).define_singleton_method(:write_lines) { |_line| raise IOError }
      message = RSMP::Watchdog.new('wTs' => connection.clock.to_s)
      result = connection.send_message(message)

      expect(result.failure.code).to be == :disconnected
      expect(result.failure.context[:session_id]).to be == session
      expect(connection.state).to be == :disconnected
      connection.wait_for_state!(:ready, timeout: config[:timeout])
      expect(connection.session_id).to be == session + 1
    end
  end

  it 'accepts a non-first supported legacy SXL without requesting a switch' do
    config[:site_settings]['core_version'] = '3.2.2'
    config[:site_settings]['sxls'] = { 'tlc' => '1.0.15' }
    config[:supervisor_settings]['default']['sxls'] = { 'tlc' => ['1.2.1', '1.0.15'] }

    with_async_context(context: lambda {
      supervisor.start
      supervisor.ready_condition.wait
      site.start
    }) do |task|
      connection = site.proxies.first
      task.with_timeout(config[:timeout]) { task.sleep(0.001) until connection.ready? }
      expect(connection.session_id).to be == 1
      expect(supervisor.proxies.first.sxl_version).to be == '1.0.15'
    end
  end

  it 'works with a core-only 3.3.0 connection' do
    config[:site_settings]['core_version'] = '3.3.0'
    config[:site_settings]['sxls'] = {}
    config[:site_settings]['components'] = { 'device' => { 'sensor/1' => {} } }
    config[:site_settings]['send_after_connect'] = false
    config[:supervisor_settings]['default']['core_version'] = '3.3.0'
    config[:supervisor_settings]['default']['sxls'] = {}

    with_async_context(context: lambda {
      supervisor.start
      supervisor.ready_condition.wait
      site.start
    }) do |_task|
      site_proxy = supervisor.wait_for_site! config[:site_id], timeout: config[:timeout]
      supervisor_proxy = site.wait_for_supervisor! config[:ip], timeout: config[:timeout]

      site_proxy.wait_for_state! :ready, timeout: config[:timeout]
      supervisor_proxy.wait_for_state! :ready, timeout: config[:timeout]

      expect(site_proxy.accepted_sxls).to be == []
      expect(supervisor_proxy.accepted_sxls).to be == []
      expect(site_proxy.schemas).to be == { core: '3.3.0' }
      expect(supervisor_proxy.schemas).to be == { core: '3.3.0' }
      expect(site.main).to be_nil
      expect(site_proxy.site_aggregated_status).to be == Array.new(8, false)
      exchange = site_proxy.request_aggregated_status_and_collect!(within: config[:timeout])
      expect(exchange.request.attributes.key?('cId')).to be == false
    end
  end

  %w[3.1.2 3.1.3 3.1.4 3.1.5 3.2.0 3.2.1 3.2.2].each do |version|
    it "preserves the legacy handshake for Core #{version}" do
      config[:site_settings]['core_version'] = version
      config[:site_settings]['sxls'] = { 'tlc' => '1.0.15' }
      config[:supervisor_settings]['default']['core_version'] = version
      config[:supervisor_settings]['default']['sxls'] = { 'tlc' => '1.0.15' }
      with_async_context(context: lambda {
        supervisor.start
        supervisor.ready_condition.wait
        site.start
      }) do |_task|
        peer = supervisor.wait_for_site!(config[:site_id], timeout: config[:timeout])
        remote = site.wait_for_supervisor!(config[:ip], timeout: config[:timeout])
        peer.wait_for_state!(:ready, timeout: config[:timeout])
        remote.wait_for_state!(:ready, timeout: config[:timeout])
        expect(peer.core_version).to be == version
        expect(peer.site_aggregated_status).to be_nil
        expect(remote.core_version).to be == version
      end
    end
  end

  it 'builds proxies for reversed client/server roles' do
    config[:port] = 13_112
    config[:site_settings]['connection_role'] = 'server'
    config[:site_settings]['ip'] = '127.0.0.1'
    config[:site_settings]['port'] = config[:port]
    config[:site_settings]['core_version'] = '3.3.0'
    config[:supervisor_settings]['connection_role'] = 'client'
    config[:supervisor_settings]['sites'] = {
      config[:site_id] => {
        'core_version' => '3.3.0',
        'sxls' => { 'tlc' => RSMP::Schema.latest_version(:tlc) },
        'supervisors' => [{ 'ip' => '127.0.0.1', 'port' => config[:port] }]
      }
    }

    expect(site.proxies).to be == []
    supervisor.send(:build_outbound_proxies)

    expect(supervisor.proxies.size).to be == 1
    expect(supervisor.proxies.first).to be_a(RSMP::SiteProxy)
    expect(supervisor.proxies.first.site_id).to be == config[:site_id]
  end

  it 'connects two identified reverse supervisors from the same IP independently' do
    ip = '127.0.0.1'
    config[:site_settings].merge!('connection_role' => 'server', 'ip' => ip, 'port' => config[:port], 'core_version' => '3.3.0')
    keys = %w[west east].each
    site.define_singleton_method(:supervisor_peer_key) { |_socket| keys.next }
    site.start
    site.ready_condition.wait
    supervisors = []
    %w[west east].each do |key|
      endpoint = { 'ip' => ip, 'port' => config[:port] }
      settings = { 'connection_role' => 'client', 'site_id' => "CONTROL-#{key}",
                   'sites' => { config[:site_id] => { 'supervisors' => [endpoint] } } }
      node = RSMP::Supervisor.new(supervisor_settings: settings, log_settings: config[:log_settings])
      supervisors << node
      node.start
      peer = site.wait_for_supervisor!(ip, peer_key: key, timeout: config[:timeout])
      peer.wait_for_state!(:ready, timeout: config[:timeout])
      expect(peer.supervisor_id).to be == "CONTROL-#{key}"
      expect(site.find_supervisor(ip, port: peer.port)).to be == peer
    end
    expect(site.proxies.map(&:peer_key)).to be == %w[west east]
  ensure
    supervisors&.each(&:stop)
    site.stop
  end

  it 'applies a plan command over a reverse TLC connection and preserves it after a rejected command' do
    endpoint = { 'ip' => '127.0.0.1', 'port' => config[:port] }
    settings = { 'core_version' => '3.3.0', 'sxls' => { 'tlc' => '1.3.0' },
                 'components' => { 'main' => { 'C1' => {} } }, 'security_codes' => { '2' => '2222' } }
    config[:supervisor_settings].merge!('connection_role' => 'client',
                                        'sites' => { config[:site_id] => settings.merge('supervisors' => [endpoint]) })
    controller = RSMP::TLC::TrafficControllerSite.new(
      site_settings: settings.merge(endpoint, 'site_id' => config[:site_id], 'connection_role' => 'server',
                                              'signal_plans' => { '1' => { 'cycle_time' => 60 } }),
      log_settings: config[:log_settings]
    )
    controller.start
    controller.ready_condition.wait
    supervisor.start
    peer = supervisor.proxies.first
    peer.wait_for_state!(:ready, timeout: config[:timeout])
    expect(peer.tlc.set_cycle_time(plan: 1, cycle_time: 75, within: config[:timeout]).success?).to be == true
    failure = peer.tlc.set_cycle_time(plan: 2, cycle_time: 30, within: config[:timeout])
    expect(failure.failure?).to be == true
    exchange = peer.request_status_and_collect!({ S0028: [:status] }, within: config[:timeout])
    expect(exchange.collection.messages.last.attributes['sS'].first.values_at('s', 'q')).to be == [%w[01-75], 'recent']
  ensure
    supervisor.stop
    controller&.stop
  end

  it 'replays outage events to the same supervisor after reverse-role reconnects' do
    ip = '127.0.0.1'
    config[:site_settings].merge!('connection_role' => 'server', 'ip' => ip, 'port' => config[:port],
                                  'core_version' => '3.3.0', 'components' => { 'device' => { 'a' => {} } })
    config[:supervisor_settings].merge!(
      'connection_role' => 'client',
      'sites' => { config[:site_id] => { 'supervisors' => [{ 'ip' => ip, 'port' => config[:port] }],
                                         'core_version' => '3.3.0', 'sxls' => { 'tlc' => '1.3.0' },
                                         'intervals' => { 'reconnect' => 0.1 } } }
    )
    site.start
    site.ready_condition.wait
    supervisor.start
    peer = supervisor.proxies.first
    peer.wait_for_state!(:ready, timeout: config[:timeout])
    proxy = site.wait_for_supervisor!(ip, timeout: config[:timeout])
    proxy.wait_for_state!(:ready, timeout: config[:timeout])
    TCPSocket.open(ip, config[:port]) { |duplicate| expect(duplicate.read(1)).to be_nil }

    2.times do
      session = proxy.session_id
      proxy.disconnect!
      proxy.wait
      peer.wait_for_state!(:disconnected, timeout: config[:timeout])
      expect(site.find_supervisor(ip)).to be_nil
      id = RSMP::Message.make_m_id
      collector = RSMP::Collector.new(peer, num: 1, timeout: config[:timeout],
                                            predicate: ->(message) { message.m_id == id })
      collector.start
      expect(proxy.send_site_aggregated_status(m_id: id).value!.buffered?).to be == true
      expect(collector.wait!.first.m_id).to be == id
      expect(site.find_supervisor(ip)).to be == proxy
      expect(proxy.session_id).to be == session + 1
      expect(proxy.message_buffer).to be == []
      expect(site.proxies).to be == [proxy]
    end
  ensure
    supervisor.stop
    site.stop
  end

  it 'stores useAlarms false from a 3.3.0 Version response' do
    config[:site_settings]['core_version'] = '3.3.0'
    config[:site_settings]['components'] = { 'device' => { 'sensor/1' => {} } }
    config[:supervisor_settings]['default']['core_version'] = '3.3.0'
    config[:supervisor_settings]['default']['use_alarms'] = false

    with_async_context(context: lambda {
      supervisor.start
      supervisor.ready_condition.wait
      site.start
    }) do |_task|
      supervisor_proxy = site.wait_for_supervisor! config[:ip], timeout: config[:timeout]
      supervisor_proxy.wait_for_state! :ready, timeout: config[:timeout]

      expect(supervisor_proxy.use_alarms?).to be == false
    end
  end

  with 'Core 3.3.0 handshake' do
    include ProxyHelper

    let(:core_version) { '3.3.0' }
    let(:site) do
      build_site(core_version: core_version, 'sxls' => { 'tlc' => '1.3.0' },
                 'components' => { 'device' => { 'a' => {}, 'b' => {} } })
    end

    it 'allows the supervisor to become ready after rejecting the initial status' do
      proxy = build_site_proxy(core_version: core_version, state: :connected,
                               component_list_received: true, outgoing_watchdog_acknowledged: true)
      proxy.define_singleton_method(:start_watchdog) { nil }
      bits = Array.new(8, false)
      bits[5] = true
      status = RSMP::AggregatedStatus.new('aSTS' => RSMP::Clock.to_s, 'se' => bits)
      expect(proxy.process_packet(JSON.generate(status.attributes)).failure?).to be == true
      expect(messages(proxy).last['type']).to be == 'MessageNotAck'
      expect(proxy.ready?).to be == true
      expect(proxy.site_aggregated_status).to be_nil
    end

    it 'completes the site handshake on either acknowledgement of the initial status only' do
      [RSMP::MessageAck, RSMP::MessageNotAck].each do |klass|
        proxy = build_supervisor_proxy(site, core_version: core_version).tap(&:build_sxl_interfaces)
        proxy.instance_variable_set(:@state, :connected)
        completions = []
        proxy.define_singleton_method(:handshake_complete) do
          completions << true
          self.state = :ready
        end
        proxy.component_list_acknowledged
        initial = messages(proxy).last
        expect(initial['type']).to be == 'AggregatedStatus'
        expect(proxy.ready?).to be == false
        proxy.process_ack(RSMP::MessageAck.new('oMId' => RSMP::Message.make_m_id))
        expect(completions).to be == []
        ack = klass.new('oMId' => initial['mId'], 'rea' => 'test')
        klass == RSMP::MessageAck ? proxy.process_ack(ack) : proxy.process_not_ack(ack)
        expect(completions).to be == [true]
        proxy.component_list_acknowledged
        expect(completions).to be == [true]
      end
    end

    it 'sends component and site status changes made while the initial status awaits acknowledgement' do
      proxy = build_supervisor_proxy(site, core_version: core_version).tap(&:build_sxl_interfaces)
      site.instance_variable_set(:@proxies, [proxy])
      proxy.instance_variable_set(:@state, :connected)
      proxy.define_singleton_method(:start_watchdog) { nil }
      proxy.send_component_list
      proxy.component_list_acknowledged
      initial = messages(proxy).last
      site.components['a'].update_metadata(name: 'Updated during handshake')
      site.components['a'].set_aggregated_status(:local_control)
      expect(messages(proxy).size).to be == 2
      proxy.process_ack(RSMP::MessageAck.new('oMId' => initial['mId']))
      expect(proxy.ready?).to be == true
      updates = messages(proxy).last(2)
      expect(updates.map { |message| message['type'] }).to be == %w[ComponentList AggregatedStatus]
      expect(updates.first['components'].first['name']).to be == 'Updated during handshake'
      expect(updates.last['se'][0]).to be == true
    end
  end
end
