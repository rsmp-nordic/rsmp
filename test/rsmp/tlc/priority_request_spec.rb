require_relative '../../support/proxy_helper'

describe 'TLC signal priority requests' do
  include ProxyHelper

  let(:site) do
    settings = { 'core_version' => '3.3.0', 'sxls' => { 'tlc' => '1.3.0' },
                 'components' => { 'main' => { 'C1' => {} }, 'signal_group' => { 'G1' => {} } } }
    RSMP::TLC::TrafficControllerSite.new(site_settings: settings, log_settings: { 'active' => false })
  end
  let(:peer) { build_supervisor_proxy(site, core_version: '3.3.0').tap(&:build_sxl_interfaces) }

  def request(type, **)
    args = RSMP::CommandList.new('M0022', 'requestPriority', requestId: 'trip', type: type, **)
    message = RSMP::CommandRequest.new('cId' => 'C1', 'arg' => args.to_a)
    peer.process_packet(message.attributes.to_json)
    messages(peer).last.fetch('type')
  end

  def subscribe(recipient, code, interval)
    item = { 'sCI' => code, 'n' => 'status', 'uRt' => interval.to_s, 'sOc' => false }
    msg = RSMP::StatusSubscribe.new('cId' => 'C1', 'sS' => [item])
    expect(recipient.process_packet(msg.attributes.to_json).success?).to be == true
    recipient.get_status_subscribe_interval('C1', code, 'status').fetch(:last_sent_at)
  end

  def states(recipient)
    messages(recipient).last.fetch('sS').first.fetch('s').map { |priority| priority.fetch('s') }
  end

  it 'delivers terminal state once per S0033 subscriber, including a retry after a failed send' do
    slow, unrelated = [1001, 1002].map do |port|
      build_supervisor_proxy(site, port: port, core_version: '3.3.0').tap(&:build_sxl_interfaces)
    end
    site.proxies.push(peer, slow, unrelated)
    now = site.clock.now
    mock(site.clock).replace(:now) { now }
    fast_start = subscribe(peer, 'S0033', 1)
    slow_start = subscribe(slow, 'S0033', 10)
    other_start = subscribe(unrelated, 'S0015', 1)
    request('new', signalGroupId: 'G1')
    now += 1
    site.timer(now)
    request('cancel')
    unrelated.status_update_timer(other_start + 1)
    peer.status_update_timer(fast_start + 1)
    expect(states(peer)).to be == ['completed']
    peer.status_update_timer(fast_start + 2)
    expect(states(peer)).to be == []
    sender = slow.method(:send_status_samples)
    offline = true
    mock(slow).replace(:send_status_samples) do |*args|
      offline ? RSMP::Result.failure(:disconnected, message: 'No transport', source: :transport) : sender.call(*args)
    end
    slow.status_update_timer(slow_start + 10)
    expect(site.main.priority_list.first.fetch('s')).to be == 'completed'
    offline = false
    slow.status_update_timer(slow_start + 11)
    expect(states(slow)).to be == ['completed']
    expect(site.main.priority_list).to be == []
  end

  [{ signalGroupId: 'G1' }, { inputId: '1' }, { connectionId: '0' }, { approachId: '2' },
   { laneInId: '0' }, { laneInId: '1', laneOutId: '2' }, { priorityId: '3' }].each do |target|
    it "retains #{target.keys.join('/')} and applies updates to the existing request" do
      expect(request('new', **target, level: '1', eta: '15')).to be == 'CommandResponse'
      priority = site.main.find_priority('trip')
      expect(priority.reference.transform_values(&:to_s)).to be == target.transform_keys(&:to_s)
      expect(request('update', level: '5')).to be == 'CommandResponse'
      expect([priority.level, priority.eta]).to be == [5, 15]
      expect(request('update', eta: '7')).to be == 'CommandResponse'
      expect([priority.level, priority.eta]).to be == [5, 7]
      expect(request('update', laneInId: '3', level: '9')).to be == 'MessageNotAck'
      expect(priority.level).to be == 5
    end
  end

  it 'can retry a rejected reference without encountering a partially created request' do
    [{}, { laneOutId: '2' }, { signalGroupId: 'C1' }, { inputId: '99' }, { inputId: '1', laneInId: '2' }].each do |invalid|
      expect(request('new', **invalid)).to be == 'MessageNotAck'
      expect(site.main.priority_list).to be == []
    end
    expect(request('new', inputId: '1')).to be == 'CommandResponse'
    expect(site.main.priority_list.size).to be == 1
  end
end
