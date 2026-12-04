require_relative '../support/proxy_helper'

describe 'Incoming alarm history' do
  include ProxyHelper

  def alarm_at(second, active:)
    RSMP::AlarmIssue.new('cId' => 'C1', 'aCId' => 'A0301', 'aTs' => format('2025-01-01T10:00:%02d.000Z', second),
                         'ack' => 'notAcknowledged', 'aS' => active ? 'Active' : 'inActive',
                         'sS' => 'notSuspended', 'cat' => 'D', 'pri' => '2', 'rvs' => [])
  end

  %w[3.2.2 3.3.0].each do |version|
    it "acknowledges and distributes older events without replacing current state on Core #{version}" do
      peer = build_site_proxy(core_version: version, accepted_sxls: [{ 'name' => 'tlc', 'version' => '1.2.1' }])
      peer.build_sxl_interfaces
      events = []
      observer = Object.new
      observer.define_singleton_method(:receive_event) { |event| events << event }
      peer.node.add_event_receiver(observer)
      queue = RSMP::Queue.new(peer, filter: RSMP::Filter.new(type: 'Alarm'))
      queue.start
      current, old, middle, newest = [30, 10, 20, 40].map { |second| alarm_at(second, active: second != 30) }

      expect(peer.process_packet(current.attributes.to_json).success?).to be == true
      state = peer.find_component('C1').get_alarm_state('A0301')
      snapshot = state.to_hash
      [old, middle].each do |historical|
        expect(peer.process_packet(historical.attributes.to_json).success?).to be == true
        expect(state.to_hash).to be == snapshot
      end
      expect(peer.process_packet(newest.attributes.to_json).success?).to be == true
      expect(state.active).to be == true
      expect(state.timestamp).to be == RSMP::Clock.parse(newest.attribute('aTs'))
      all = [current, old, middle, newest]
      expect(messages(peer).map { |reply| reply.values_at('type', 'oMId') }).to be == all.map { |alarm| ['MessageAck', alarm.m_id] }
      expect(queue.messages.map(&:m_id)).to be == all.map(&:m_id)
      expect(events.map { |event| [event.type, event.message.m_id] }).to be == [old, middle].map { |alarm| [:historical_alarm, alarm.m_id] }
    end
  end

  it 'leaves state intact when a caller requires chronological updates' do
    component = build_site(core_version: '3.2.2').main
    state = RSMP::AlarmState.create_from_message(component, alarm_at(30, active: true))
    snapshot = state.to_hash
    [10, 20].each do |second|
      expect { state.update_from_message(alarm_at(second, active: false)) }.to raise_exception(RSMP::TimestampError)
      expect(state.to_hash).to be == snapshot
    end
  end

  it 'reports suspension and resume while tracking activity without issuing suspended alarms' do
    site = build_site(core_version: '3.3.0', 'components' => { 'main' => { 'C1' => {} } },
                      'sxls' => { 'tlc' => '1.2.1' })
    peer = build_supervisor_proxy(site, core_version: '3.3.0')
    site.proxies << peer
    component = site.main
    code = 'A0301'
    component.suspend_alarm(code)
    component.activate_alarm(code)
    expect(site.site_aggregated_status[3]).to be == true
    component.deactivate_alarm(code)
    expect(site.site_aggregated_status[3]).to be == false
    component.activate_alarm(code)
    component.resume_alarm(code)
    component.deactivate_alarm(code)
    alarms = messages(peer).select { |message| message['type'] == 'Alarm' }
    expect(alarms.map { |alarm| alarm.values_at('aSp', 'sS', 'aS') }).to be ==
                                                                         [%w[Suspend Suspended inActive], %w[Suspend notSuspended Active], %w[Issue notSuspended inActive]]
  end
end
