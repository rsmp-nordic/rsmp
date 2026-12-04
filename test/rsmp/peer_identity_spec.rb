require_relative '../support/proxy_helper'

describe 'Version peer identities' do
  include ProxyHelper

  it 'records the informational supervisor ID for the current modern session' do
    site = build_site(core_version: '3.3.0', 'sxls' => {})
    peer = build_supervisor_proxy(site, core_version: nil, state: :connected, version_determined: false)
    peer.define_singleton_method(:start_timer) { nil }
    peer.start_handshake
    response = RSMP::Version.new('step' => 'Response', 'RSMP' => [{ 'vers' => '3.3.0' }],
                                 'supervisorId' => 'CONTROL-A', 'SXLS' => [], 'useAlarms' => false)
    expect(peer.process_packet(response.attributes.to_json).success?).to be == true
    expect(peer.supervisor_id).to be == 'CONTROL-A'
    peer.begin_session
    expect(peer.supervisor_id).to be_nil
  end

  it 'retains and echoes all reported legacy site IDs while routing by the primary ID' do
    ids = %w[TLC001 TLC002]
    settings = { 'core_version' => '3.2.2', 'sxls' => [{ 'name' => 'tlc', 'version' => '1.2.1' }] }
    peer = build_site_proxy(core_version: nil, site_settings: settings, state: :connected, version_determined: false)
    peer.define_singleton_method(:start_timer) { nil }
    request = RSMP::Version.new('RSMP' => [{ 'vers' => '3.2.2' }], 'SXL' => '1.2.1',
                                'siteId' => ids.map { |id| { 'sId' => id } })
    expect(peer.process_packet(request.attributes.to_json).success?).to be == true
    expect(peer.site_id).to be == 'TLC001'
    expect(peer.site_ids).to be == ids
    expect(peer.site_ids).to be(:frozen?)
    expect(messages(peer).last.fetch('siteId')).to be == request.attribute('siteId')
  end
end
