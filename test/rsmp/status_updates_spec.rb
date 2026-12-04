require_relative '../support/proxy_helper'

describe 'Site status updates' do
  include ProxyHelper

  def status_peer(version)
    site = build_site(core_version: version, 'sxls' => { 'tlc' => '1.0.7' },
                      'components' => { 'device' => { 'C1' => {} } })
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

  RSMP::Schema.core_versions.each do |version|
    explicit = Gem::Version.new(version) >= Gem::Version.new('3.1.5')
    it "honors the interval and change triggers defined by Core #{version}" do
      peer, component = status_peer(version)
      value = 'A'
      component.define_singleton_method(:get_status) { |*| [value, 'recent'] }
      start = subscribe(peer, '10', explicit ? true : nil)
      expect(updates(peer)).to be == ['A']
      value = 'B'
      peer.status_update_timer(start + 2)
      expect(updates(peer)).to be == (explicit ? %w[A B] : ['A'])
      peer.status_update_timer(start + 12)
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
