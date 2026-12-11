require_relative '../support/proxy_helper'

describe 'Site status updates' do
  include ProxyHelper

  def status_peer(version, buffer: false)
    site = build_site(core_version: version, 'sxls' => { 'tlc' => '1.0.7' },
                      'message_buffer' => { 'directory' => ':memory:', 'statuses' => buffer },
                      'components' => { 'main' => { 'C1' => {} } })
    peer = build_supervisor_proxy(site, core_version: version,
                                        accepted_sxls: [{ 'name' => 'tlc', 'version' => '1.0.7' }])
    peer.build_sxl_interfaces
    [peer, site.components.fetch('C1')]
  end

  def subscribe(peer, rate, on_change)
    item = { 'sCI' => 'S0001', 'n' => 'signalgroupstatus', 'uRt' => rate }
    item['sOc'] = on_change unless on_change.nil?
    request = RSMP::StatusSubscribe.new('cId' => 'C1', 'sS' => [item])
    peer.apply_nts_message_attributes(request)
    expect(peer.process_packet(request.attributes.to_json).success?).to be == true
    peer.get_status_subscribe_interval('C1', 'S0001', 'signalgroupstatus').fetch(:last_sent_at)
  end

  def updates(peer)
    messages(peer).select { |message| message['type'] == 'StatusUpdate' }.map { |message| message['sS'].first['s'] }
  end

  it 'exposes only the correctly spelled subscription handlers' do
    peer, = status_peer('3.2.2')
    expect(peer.respond_to?(:process_status_subscribe)).to be == true
    expect(peer.respond_to?(:process_status_unsubscribe)).to be == true
    expect(peer.respond_to?(:process_status_subcribe)).to be == false
    expect(peer.respond_to?(:process_status_unsubcribe)).to be == false
  end

  it 'keeps other legacy subscribers running after rejection and component removal' do
    active, component = status_peer('3.2.2')
    site = active.site
    other = build_supervisor_proxy(site, core_version: '3.2.2').tap(&:build_sxl_interfaces)
    site.proxies.push(other, active)
    component.define_singleton_method(:get_status) { |*| %w[A recent] }
    start = subscribe(active, '1', false)
    arg = { 'sCI' => 'S0001', 'n' => 'signalgroupstatus', 'uRt' => '1', 'sOc' => false }
    missing = RSMP::StatusSubscribe.new('cId' => 'missing', 'sS' => [arg])
    other.apply_nts_message_attributes(missing)
    expect(other.process_packet(missing.attributes.to_json).failure?).to be == true
    expect(messages(other).map { |reply| reply.values_at('type', 'oMId') }).to be == [['MessageNotAck', missing.m_id]]
    expect(other.get_status_subscribe_interval('missing', 'S0001', 'signalgroupstatus')).to be_nil

    temporary = RSMP::Component.new(node: site, id: 'temporary')
    temporary.define_singleton_method(:get_status) { |*| %w[B recent] }
    site.add_component(temporary)
    other.process_status_subscribe(RSMP::StatusSubscribe.new('cId' => 'temporary', 'sS' => [arg]))
    site.remove_component('temporary')
    site.tick_status_subscriptions(start + 2)
    expect(other.get_status_subscribe_interval('temporary', 'S0001', 'signalgroupstatus')).to be_nil
    expect(updates(active)).to be == %w[A A]
  end

  it 'routes legacy alarms only to the primary while all three supervisors retain independent subscriptions' do
    endpoints = %w[secondary primary secondary].map.with_index do |role, i|
      { 'ip' => '127.0.0.1', 'port' => 12_120 + i, 'role' => role }
    end
    site = build_site(core_version: '3.2.2', 'supervisors' => endpoints)
    site.main.define_singleton_method(:get_status) { |*| %w[A recent] }
    starts = site.proxies.map.with_index do |peer, i|
      configure_proxy(peer, core_version: '3.2.2').build_sxl_interfaces
      subscribe(peer, (i + 1).to_s, false)
    end
    site.send_alarm(RSMP::AlarmIssue.new(site.main.get_alarm_state('A0001').to_hash))
    expect(site.proxies.map { |peer| messages(peer).count { |m| m['type'] == 'Alarm' } }).to be == [0, 1, 0]
    site.tick_status_subscriptions(starts.max + 1)
    expect(site.proxies.map { |peer| updates(peer).size }).to be == [2, 1, 1]
    secondary = site.proxies.first
    configure_proxy(secondary, core_version: '3.3.0', use_alarms: true)
    expect(secondary.use_alarms?).to be == true
    configure_proxy(secondary, core_version: '3.1.5')
    expect(secondary.use_alarms?).to be == true
    endpoints.first['role'] = 'primary'
    expect { build_site(core_version: '3.2.2', 'supervisors' => endpoints) }.to raise_exception(RSMP::ConfigurationError)
  end

  %w[3.1.4 3.2.2 3.3.0].each do |version|
    it "sends a quality change with an unchanged value once on Core #{version}" do
      peer, component = status_peer(version)
      quality = 'recent'
      component.define_singleton_method(:get_status) { |*| ['A', quality] }
      start = subscribe(peer, '0', version == '3.1.4' ? nil : true)
      quality = 'old'
      peer.status_update_timer(start + 1)
      peer.status_update_timer(start + 2)
      quality = 'recent'
      peer.status_update_timer(start + 3)
      values = messages(peer).select { |message| message['type'] == 'StatusUpdate' }
      expect(values.map { |message| message['sS'].first.values_at('s', 'q') }).to be ==
                                                                                  [%w[A recent], %w[A old], %w[A recent]]
    end
  end

  it 'retries a failed periodic sample on the next tick and notifies the component only on delivery' do
    peer, component = status_peer('3.3.0')
    component.define_singleton_method(:get_status) { |*| %w[A recent] }
    callbacks = []
    component.define_singleton_method(:status_updates_sent) { callbacks << :sent }
    start = subscribe(peer, '10', false)
    callbacks.clear
    protocol = peer.instance_variable_get(:@protocol)
    peer.instance_variable_set(:@protocol, nil)
    peer.status_update_timer(start + 10)
    expect(callbacks).to be == []
    peer.instance_variable_set(:@protocol, protocol)
    peer.status_update_timer(start + 11)
    peer.status_update_timer(start + 12)
    expect(updates(peer)).to be == %w[A A]
    expect(callbacks).to be == [:sent]
  end

  it 'commits only the attributes accepted by the outage buffer' do
    peer, component = status_peer('3.3.0', buffer: [{ 'sCI' => 'S0001', 'n' => 'signalgroupstatus' }])
    state = { 'signalgroupstatus' => 'A', 'cyclecounter' => 1 }
    component.define_singleton_method(:get_status) { |_code, name, *_| [state.fetch(name), 'recent'] }
    items = state.keys.map { |name| { 'sCI' => 'S0001', 'n' => name, 'uRt' => '0', 'sOc' => true } }
    peer.process_status_subscribe(RSMP::StatusSubscribe.new('cId' => 'C1', 'sS' => items))
    start = peer.get_status_subscribe_interval('C1', 'S0001', 'cyclecounter').fetch(:last_sent_at)
    state.merge!('signalgroupstatus' => 'B', 'cyclecounter' => 2)
    protocol = peer.instance_variable_get(:@protocol)
    peer.instance_variable_set(:@protocol, nil)
    peer.status_update_timer(start + 1)
    peer.status_update_timer(start + 2)
    expect(peer.message_buffer.map { |message| message.attribute('sS').map { |item| item['n'] } }).to be == [['signalgroupstatus']]
    peer.instance_variable_set(:@protocol, protocol)
    peer.status_update_timer(start + 3)
    expect(messages(peer).last.fetch('sS').map { |item| item.values_at('n', 's') }).to be == [%w[cyclecounter 2]]
  end

  it 'keeps a pending write from advancing a replacement subscription' do
    peer, component = status_peer('3.3.0')
    value = 'A'
    component.define_singleton_method(:get_status) { |*| [value, 'recent'] }
    start = subscribe(peer, '10', true)
    gate = Async::Promise.new
    protocol = ProxyHelper::CapturingProtocol.new { |line| gate.wait if JSON.parse(line).dig('sS', 0, 's') == 'B' }
    peer.instance_variable_set(:@protocol, protocol)
    value = 'B'
    pending = Async { peer.status_update_timer(start + 1) }
    peer.status_update_timer(start + 2)
    expect(updates(peer)).to be == ['B']
    value = 'C'
    replacement = subscribe(peer, '10', true)
    gate.resolve(true)
    pending.wait
    peer.status_update_timer(replacement + 1)
    expect(updates(peer)).to be == %w[B C]
  ensure
    pending&.stop
  end

  RSMP::Schema.core_versions.each do |version|
    explicit = Gem::Version.new(version) >= Gem::Version.new('3.1.5')
    it "honors the interval and change triggers defined by Core #{version}" do
      peer, component = status_peer(version)
      value = 'A'
      component.define_singleton_method(:get_status) { |*| [value, 'recent'] }
      start = subscribe(peer, '10', explicit ? true : nil)
      expect(updates(peer)).to be == ['A']
      value = 'B'
      change_at = start + 2
      peer.status_update_timer(change_at)
      expect(updates(peer)).to be == (explicit ? %w[A B] : ['A'])
      peer.status_update_timer(change_at + 10)
      expect(updates(peer)).to be == (explicit ? %w[A B B] : %w[A B])

      start = subscribe(peer, '0', explicit ? true : nil)
      before = updates(peer)
      value = 'C'
      peer.status_update_timer(start + 1)
      peer.status_update_timer(start + 2)
      expect(updates(peer)).to be == before + ['C']
    end
  end
end
