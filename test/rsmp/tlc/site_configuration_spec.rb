require_relative '../../support/proxy_helper'

describe RSMP::TLC::TrafficControllerSite do
  include ProxyHelper

  it 'constructs the default controller without options' do
    expect(subject.new.main.c_id).to be == 'C1'
  end

  it 'builds the controller before its signal groups and detectors regardless of YAML order' do
    groups = { 'signal_group' => { 'G1' => {} }, 'detector_logic' => { 'D1' => {} }, 'main' => { 'C1' => {} } }
    site = subject.new(site_settings: { 'core_version' => '3.3.0', 'components' => groups })
    expect(site.main.get_status('S0017', 'number').first).to be == 1
    expect(site.main.get_status('S0016', 'number').first).to be == 1
  end

  it 'names unsupported TLC groups in a configuration error' do
    settings = { 'components' => { 'mistyped' => { 'D1' => {} }, 'main' => { 'C1' => {} } } }
    expect { subject.new(site_settings: settings) }.to raise_exception(RSMP::ConfigurationError, message: be =~ /mistyped.*D1/)
  end

  it 'requires an explicit target when a Core 3.3 peer has no main component' do
    peer = build_site_proxy(core_version: '3.3.0', accepted_sxls: [{ 'name' => 'tlc', 'version' => '1.3.0' }])
    peer.build_sxl_interfaces
    expect(peer.send_command([]).failure.code).to be == :missing_component
    expect(peer.request_status({ S0014: [:status] }).failure.code).to be == :missing_component
    expect(peer.tlc.wait_for_status('plan', []).failure.code).to be == :missing_component
    result = peer.request_status({ S0014: [:status] }, component: 'C2')
    expect(result.success?).to be == true
    expect(messages(peer).last.fetch('cId')).to be == 'C2'
  end
end
