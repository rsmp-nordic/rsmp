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
