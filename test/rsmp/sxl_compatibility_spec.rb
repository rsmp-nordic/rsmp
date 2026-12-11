require_relative '../support/proxy_helper'

describe 'Core and SXL version compatibility' do
  include ProxyHelper

  def site_version(tlc)
    { 'name' => 'tlc', 'version' => tlc }
  end

  def version_message(core, tlc, step)
    attributes = { 'siteId' => [{ 'sId' => 'C1' }], 'RSMP' => [{ 'vers' => core }], 'SXL' => tlc }
    if core == '3.3.0'
      item = site_version(tlc)
      item['status'] = 'ok' if step == 'Response'
      attributes.merge!('SXLS' => [item], 'step' => step)
    end
    RSMP::Version.new(attributes)
  end

  it 'rejects overlapping accepted SXLs in either role but permits a non-overlapping selection' do
    path = File.join(RSMP::Schema.schema_root_path, 'tlc')
    RSMP::Schema.load_schema_type(:duplicate, path, force: true)
    versions = { 'tlc' => '1.3.0', 'duplicate' => '1.3.0' }
    items = versions.map { |name, version| { 'name' => name, 'version' => version } }
    site = build_site(core_version: '3.3.0', 'sxls' => versions)
    equipment = build_supervisor_proxy(site, core_version: '3.3.0')
    supervisor = build_site_proxy(core_version: '3.3.0', site_settings: { 'sxls' => items })
    request = RSMP::Version.new('SXLS' => items)
    response = RSMP::Version.new('SXLS' => items.map { |item| item.merge('status' => 'ok') })
    [[supervisor, request], [equipment, response]].each do |peer, message|
      expect { peer.check_sxl_version(message) }.to raise_exception(RSMP::HandshakeError, message: be =~ /A0001.*tlc.*duplicate/)
    end
    supervisor.check_sxl_version(RSMP::Version.new('SXLS' => [items.first]))
    expect(supervisor.sxl_interfaces.keys).to be == ['tlc']
  ensure
    RSMP::Schema.remove_schema_type(:duplicate)
  end

  RSMP::Schema.versions(:tlc).each do |tlc|
    path = File.join(RSMP::Schema.schema_root_path, 'tlc', tlc, 'source/sxl.yaml')
    minimum = Gem::Version.new(YAML.safe_load_file(path).fetch('meta').fetch('minimum_core_version'))
    RSMP::Schema.core_versions.each do |core|
      it "checks TLC #{tlc} against Core #{core} in both roles" do
        settings = { 'sxls' => [site_version(tlc)] }
        site = build_site(core_version: core, 'sxls' => { 'tlc' => tlc })
        equipment = build_supervisor_proxy(site, core_version: core)
        supervisor = build_site_proxy(core_version: core, site_settings: settings)
        request = version_message(core, tlc, 'Request')
        response = version_message(core, tlc, 'Response')
        if Gem::Version.new(core) < minimum
          expect { equipment.check_sxl_version(response) }.to raise_exception(RSMP::HandshakeError)
          expect { supervisor.check_sxl_version(request) }.to raise_exception(RSMP::HandshakeError)
        else
          equipment.check_sxl_version(response)
          supervisor.check_sxl_version(request)
          expect(equipment.sxl_interface('tlc').version).to be == tlc
          expect(supervisor.sxl_interface('tlc').version).to be == tlc
        end
      end
    end
  end

  it 'uses the newest compatible bundled default when only the Core version is pinned' do
    { '3.1.3' => '1.0.15', '3.2' => '1.2.1', '3.3.0' => '1.3.0' }.each_pair do |core, tlc|
      site = build_site(core_version: core)
      expect(site.sxl_version).to be == tlc
      supervisor = RSMP::Supervisor.new(supervisor_settings: { 'sites' => { 'A' => { 'core_version' => core } } })
      expect(supervisor.site_id_to_site_setting('A').fetch('sxls')).to be == [site_version(tlc)]
    end
  end

  it 'offers and hints only compatible versions from a legacy preference list' do
    site = build_site(core_version: '3.2.2', 'sxls' => { 'tlc' => %w[1.3.0 1.2.1 1.0.15] })
    peer = build_supervisor_proxy(site, core_version: nil, state: :connected, version_determined: false)
    peer.start_handshake
    expect(messages(peer).first.fetch('SXL')).to be == '1.2.1'
    peer.apply_sxl_hint('hint: 1.3.0')
    expect(site.hinted_sxl_versions(peer.ip, peer.port)).to be == {}
    settings = { 'sxls' => [{ 'name' => 'tlc', 'version' => '1.3.0', 'versions' => %w[1.3.0 1.2.1] }] }
    supervisor = build_site_proxy(core_version: '3.2.2', site_settings: settings)
    request = version_message('3.2.2', '1.3.0', 'Request')
    expect { supervisor.check_sxl_version(request) }.to raise_exception(RSMP::HandshakeError, message: be =~ /hint: 1\.2\.1/)
  end

  it 'omits incompatible versions from a modern mismatch and rejects an incompatible approval' do
    settings = { 'sxls' => [{ 'name' => 'tlc', 'version' => '1.3.0', 'versions' => %w[1.2.1 1.3.0] }] }
    supervisor = build_site_proxy(core_version: '3.3.0', site_settings: settings)
    site = build_site(core_version: '3.3.0', 'sxls' => { 'tlc' => '1.3.0' })
    peer = build_supervisor_proxy(site, core_version: '3.3.0')
    peer.start_handshake
    mock(RSMP::Schema).replace(:sxl_supports_core?) { |_name, version, _core| version == '1.2.1' }
    supervisor.check_sxl_version(version_message('3.3.0', '1.3.0', 'Request'))
    expect(supervisor.accepted_sxls).to be == []
    expect(supervisor.rejected_sxls).to be == [{ 'name' => 'tlc', 'status' => 'mismatch', 'supported' => ['1.2.1'] }]
    expect { peer.check_sxl_version(version_message('3.3.0', '1.3.0', 'Response')) }
      .to raise_exception(RSMP::HandshakeError, message: be =~ /does not support Core/)
  end

  it 'offers the highest supported SXL on modern connections regardless of preference order' do
    versions = %w[1.0.8 1.0.15 1.0.9]
    site = build_site(core_version: 'all', 'sxls' => { 'tlc' => versions })
    peer = build_supervisor_proxy(site, core_version: nil, state: :connected, version_determined: false)
    peer.start_handshake
    request = messages(peer).first
    expect(request['SXLS']).to be == [site_version('1.0.15')]
    expect(request['SXL']).to be == '1.0.15'
    configure_proxy(peer, core_version: '3.2.2')
    peer.check_sxl_version(version_message('3.2.2', '1.0.15', 'Response'))
    expect(peer.accepted_sxls.first.fetch('version')).to be == '1.0.15'
    expect(site.sxls.first.fetch('versions')).to be == versions
  end

  it 'validates a modern response against the offer sent on this session' do
    site = build_site(core_version: '3.3.0', 'sxls' => { 'tlc' => %w[1.2.0 1.2.1] })
    peer = build_supervisor_proxy(site, core_version: '3.3.0')
    peer.start_handshake
    site.sxls.first.fetch('versions').replace(['1.3.0'])
    expect { peer.check_sxl_version(version_message('3.3.0', '1.3.0', 'Response')) }
      .to raise_exception(RSMP::HandshakeError)
    peer.check_sxl_version(version_message('3.3.0', '1.2.1', 'Response'))
    expect(peer.sxl_version).to be == '1.2.1'
    peer.begin_session
    peer.start_handshake
    expect(messages(peer).last.fetch('SXL')).to be == '1.3.0'
  end

  it 'resolves a scalar latest SXL to the installed release in site and supervisor settings' do
    latest = RSMP::Schema.latest_version(:tlc)
    site = build_site(core_version: '3.3.0', 'sxls' => { 'tlc' => 'latest' })
    peer = build_supervisor_proxy(site, core_version: nil, state: :connected, version_determined: false)
    peer.start_handshake
    expect(messages(peer).first.fetch('SXLS')).to be == [site_version(latest)]
    supervisor = RSMP::Supervisor.new(supervisor_settings: { 'default' => { 'sxls' => { 'tlc' => 'latest' } } })
    expect(supervisor.site_id_to_site_setting('A').fetch('sxls')).to be == [site_version(latest)]
  end

  it 'rejects a downgrade with an incompatible primary SXL before acknowledging the response' do
    site = build_site(core_version: 'all', 'sxls' => { 'tlc' => '1.3.0' })
    peer = build_supervisor_proxy(site, core_version: nil, state: :connected, version_determined: false)
    peer.start_handshake
    request = messages(peer).first
    expect(request['RSMP'].map { |item| item['vers'] }).to be(:include?, '3.2.2')
    response = version_message('3.2.2', '1.3.0', 'Response')
    expect(peer.process_packet(response.attributes.to_json).failure?).to be == true
    expect(messages(peer).last.values_at('type', 'oMId')).to be == ['MessageNotAck', response.m_id]
  end
end
