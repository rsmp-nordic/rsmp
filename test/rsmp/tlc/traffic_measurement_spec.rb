require_relative '../../support/proxy_helper'

describe 'TLC traffic measurement windows' do
  include ProxyHelper

  def measurement_peer(core, version)
    settings = { 'core_version' => core, 'sxls' => { 'tlc' => version },
                 'components' => { 'main' => { 'C1' => {} }, 'detector_logic' => { 'D1' => {}, 'D2' => {} } } }
    site = RSMP::TLC::TrafficControllerSite.new(site_settings: settings, log_settings: { 'active' => false })
    build_supervisor_proxy(site, core_version: core, accepted_sxls: [{ 'name' => 'tlc', 'version' => version }]).tap(&:build_sxl_interfaces)
  end

  def submit(peer, type, id, status, **attributes)
    code, names = status.first
    items = names.map { |name| { 'sCI' => code, 'n' => name }.merge(attributes) }
    msg = type.new('cId' => id, 'sS' => items)
    peer.apply_nts_message_attributes(msg)
    peer.process_packet(msg.attributes.to_json)
    messages(peer).last.fetch('type')
  end

  it 'rejects direct reads and change subscriptions before recording a traffic subscription' do
    peer = measurement_peer('3.3.0', '1.3.0')
    %w[S0201 S0202 S0203 S0204 S0205 S0206 S0207 S0208].zip(%w[vehicles speed occupancy P] * 2).each_with_index do |(code, name), index|
      id = index < 4 ? 'D1' : 'C1'
      expect(submit(peer, RSMP::StatusRequest, id, { code => [name] })).to be == 'MessageNotAck'
      expect(submit(peer, RSMP::StatusSubscribe, id, { code => [name] }, 'uRt' => '5', 'sOc' => true)).to be == 'MessageNotAck'
      expect(peer.get_status_subscribe_interval(id, code, name)).to be_nil
    end
  end

  it 'starts a fractional interval immediately at an exact boundary' do
    peer = measurement_peer('3.3.0', '1.3.0')
    now = Time.at(100).utc
    mock(peer.site.clock).replace(:now) { now }
    status = { 'S0201' => ['starttime'] }
    expect(submit(peer, RSMP::StatusSubscribe, 'D1', status, 'uRt' => '0', 'sOc' => false)).to be == 'MessageNotAck'
    expect(submit(peer, RSMP::StatusSubscribe, 'D1', status, 'uRt' => '0.5', 'sOc' => false)).to be == 'MessageAck'
    now += 0.5
    peer.status_update_timer(10)
    expect(messages(peer).last.fetch('sS').first.fetch('s')).to be == RSMP::Clock.to_s(Time.at(100).utc)
  end

  [%w[3.1.2 1.0.7 D1 S0201 starttime], %w[3.3.0 1.3.0 C1 S0205 start]].each do |core, tlc, id, code, start|
    it "reports complete aligned windows and preserves repeated subscriptions on TLC #{tlc}" do
      peer = measurement_peer(core, tlc)
      now = Time.at(101).utc
      mock(peer.site.clock).replace(:now) { now }
      seen = []
      peer.site.find_component('D1').traffic_measurements = lambda do |type, name, from:, to:|
        seen << [type, name, from.to_i, to.to_i]
        3
      end
      rate = { 'uRt' => '5' }
      rate['sOc'] = false if peer.use_soc?
      status = { code => [start, 'vehicles'] }
      expect(submit(peer, RSMP::StatusSubscribe, id, status, **rate)).to be == 'MessageAck'
      now = Time.at(107).utc
      peer.status_update_timer(30)
      expect(messages(peer).last.fetch('type')).to be == 'MessageAck'
      submit(peer, RSMP::StatusSubscribe, id, status, **rate)
      now = Time.at(110).utc
      peer.status_update_timer(33)
      items = messages(peer).last.fetch('sS').to_h { |item| [item['n'], item['s']] }
      expect(items.fetch(start)).to be == RSMP::Clock.to_s(Time.at(105).utc)
      expect(items.fetch('vehicles')).to be == (id == 'C1' ? '3,-1' : '3')
      expect(seen).to be == [['S0201', 'vehicles', 105, 110]]
      now = Time.at(115).utc
      peer.status_update_timer(38)
      expect(seen.last).to be == ['S0201', 'vehicles', 110, 115]
    end
  end
end
