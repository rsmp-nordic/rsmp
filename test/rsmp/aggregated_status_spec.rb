require_relative '../support/proxy_helper'

describe 'Aggregated status' do
  include ProxyHelper

  (RSMP::Schema.core_versions - ['3.3.0']).each do |version|
    it "round-trips changes and clears component status on Core #{version}" do
      site = build_site(core_version: version, 'sxls' => { 'tlc' => '1.0.15' }, 'components' => { 'main' => { 'C1' => {} } })
      sender = build_supervisor_proxy(site, core_version: version)
      receiver = build_site_proxy(core_version: version, settings: { 'sxls' => { 'tlc' => '1.0.15' } })
      local = site.main
      remote = receiver.find_component('C1')
      expect(local.aggregated_status).to be == [:normal]

      [%i[local_control rest], []].each do |keys|
        local.set_aggregated_status(keys)
        sender.send_aggregated_status(local)
        frame = messages(sender).last
        bits = RSMP::ComponentBase::AGGREGATED_STATUS_KEYS.map { |key| keys.include?(key) }
        expect(frame.fetch('se')).to be == (version == '3.1.2' ? bits.map(&:to_s) : bits)
        expect(receiver.process_packet(frame.to_json).success?).to be == true
        expect(messages(receiver).last['type']).to be == 'MessageAck'
        expect(remote.aggregated_status_bools).to be == bits
        expect(remote.aggregated_status).to be == keys
        expect(local.aggregated_status).to be == keys
      end
    end
  end

  it 'sets the communication disruption bit only for the correctly spelled key' do
    site = build_site(core_version: '3.2.2', 'sxls' => { 'tlc' => '1.2.1' })
    component = site.main
    component.set_aggregated_status(:communication_disruption)
    expect(component.aggregated_status).to be == [:communication_disruption]
    expect(component.aggregated_status_bools).to be == [false, true, false, false, false, false, false, false]

    component.set_aggregated_status(:communication_distruption)
    expect(component.aggregated_status).to be == []
  end

  it 'ignores duplicate changes and takes ownership of an assigned bit vector' do
    changes = []
    site = build_site(core_version: '3.2.2', 'sxls' => { 'tlc' => '1.2.1' })
    site.define_singleton_method(:aggregated_status_changed) { |_, options| changes << options }
    component = site.main
    component.set_aggregated_status(%i[rest local_control], source: :test)
    bits = component.aggregated_status_bools.dup
    component.aggregated_status_bools = bits
    component.set_aggregated_status(%i[local_control rest rest])
    bits.fill(false)
    component.aggregated_status_bools = bits
    bits.fill(true)
    expect(changes).to be == [{ source: :test }, {}]
    expect(component.aggregated_status_bools).to be == Array.new(8, false)
    expect(component.aggregated_status).to be == []
  end

  it 'rejects invalid legacy bit strings without replacing the last received status' do
    receiver = build_site_proxy(core_version: '3.1.2', settings: { 'sxls' => { 'tlc' => '1.0.15' } })
    bits = Array.new(8, 'false')
    bits[0] = 'invalid'
    message = RSMP::AggregatedStatus.new('cId' => 'C1', 'aSTS' => RSMP::Clock.to_s(Time.now), 'se' => bits,
                                         'fP' => nil, 'fS' => nil, 'ntsOId' => '', 'xNId' => '')
    expect(receiver.process_packet(message.attributes.to_json).failure?).to be == true
    expect(messages(receiver).map { |reply| reply['type'] }).to be == ['MessageNotAck']
    expect(receiver.find_component('C1').aggregated_status).to be == [:normal]
  end

  it 'rejects a short vector once when schema validation is disabled' do
    receiver = build_site_proxy(core_version: '3.2.2', site_settings: { 'skip_validation' => ['AggregatedStatus'] })
    message = RSMP::AggregatedStatus.new('cId' => 'C1', 'se' => [true])
    expect(receiver.process_packet(message.attributes.to_json).failure?).to be == true
    expect(messages(receiver).map { |reply| reply.values_at('type', 'oMId') }).to be == [['MessageNotAck', message.m_id]]
    expect(receiver.find_component('C1').aggregated_status).to be == [:normal]
  end

  with 'Core 3.3.0' do
    include ProxyHelper

    let(:core_version) { '3.3.0' }
    let(:site) do
      build_site(core_version: core_version, 'sxls' => { 'tlc' => '1.3.0' },
                 'components' => { 'device' => { 'a' => {}, 'b' => {} } })
    end

    it 'derives site alarm bits from active priorities while preserving each legacy component vector' do
      modern = build_supervisor_proxy(site, core_version: core_version)
      legacy = build_supervisor_proxy(site, core_version: '3.2.2', accepted_sxls: [{ 'name' => 'tlc', 'version' => '1.2.1' }])
      site.proxies.push(modern, legacy)
      component = site.components.fetch('a')
      component.set_aggregated_status(%i[local_control high_priority_alarm medium_priority_alarm low_priority_alarm rest])
      legacy_bits = messages(legacy).last.fetch('se')
      expect(legacy_bits).to be == [true, false, true, true, true, false, true, false]
      expect(messages(modern).last.fetch('se')).to be == [true, false, false, false, false, false, true, false]

      [1, 2, 3].each do |priority|
        code = format('A%04d', priority)
        component.get_alarm_state(code, priority: priority)
        component.activate_alarm(code)
        aggregate = messages(modern).select { |message| message['type'] == 'AggregatedStatus' }.last
        expect(aggregate['se'][2, 3]).to be == (1..3).map { |index| index == priority }
        component.deactivate_alarm(code)
        expect(messages(modern).last.fetch('se')[2, 3]).to be == [false, false, false]
      end
      expect(component.aggregated_status_bools).to be == legacy_bits
    end

    it 'combines all component and alarm conditions independently of accepted SXLs' do
      proxy = build_supervisor_proxy(site, core_version: core_version).tap(&:build_sxl_interfaces)
      proxy.instance_variable_set(:@accepted_sxls, [])
      expect(site.site_aggregated_status).to be == Array.new(8, false)
      site.components['a'].set_aggregated_status(%i[local_control normal])
      site.components['b'].set_aggregated_status(:rest)
      alarm = site.components['b'].get_alarm_state('A0001')
      alarm.activate
      proxy.send_aggregated_status
      status = messages(proxy).last
      expect(status['se']).to be == [true, false, false, true, false, false, true, false]
      expect(status.keys & %w[cId fP fS]).to be == []
      alarm.deactivate
      expect(site.site_aggregated_status[3]).to be == false
      site.components['a'].set_aggregated_status([])
      site.components['b'].set_aggregated_status([])
      expect(site.site_aggregated_status).to be == Array.new(8, false)
    end
  end

  with 'Core 3.2.2' do
    include ProxyHelper

    let(:core_version) { '3.2.2' }

    it 'keeps component-addressed aggregated status and normal bit on legacy connections' do
      site = build_site(core_version: core_version, 'sxls' => { 'tlc' => '1.2.1' }, 'components' => { 'main' => { 'C1' => {} } })
      proxy = build_supervisor_proxy(site, core_version: core_version).tap(&:build_sxl_interfaces)
      proxy.send_aggregated_status(site.main)
      status = messages(proxy).last
      expect(status.values_at('cId', 'fP', 'fS')).to be == ['C1', nil, nil]
      expect(status['se'][5]).to be == true
    end
  end
end
