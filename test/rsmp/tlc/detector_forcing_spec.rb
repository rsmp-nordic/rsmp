require_relative '../../support/proxy_helper'

describe 'TLC detector forcing' do
  include ProxyHelper

  let(:site) do
    settings = { 'components' => { 'main' => { 'C1' => {} }, 'detector_logic' => { 'D1' => {}, 'D2' => {} } },
                 'security_codes' => { '2' => '2222' }, 'sxls' => { 'tlc' => '1.3.0' } }
    RSMP::TLC::TrafficControllerSite.new(site_settings: settings, log_settings: { 'active' => false })
  end
  let(:peer) { build_supervisor_proxy(site, core_version: '3.3.0').tap(&:build_sxl_interfaces) }

  def status
    [site.main.get_status('S0002', 'detectorlogicstatus').first, site.main.get_status('S0021', 'detectorlogics').first]
  end

  def force(status, mode, **)
    args = RSMP::CommandList.new('M0008', 'setForceDetectorLogic', securityCode: '2222', status: status, mode: mode, **)
    msg = RSMP::CommandRequest.new('cId' => 'D1', 'arg' => args.to_a)
    expect(peer.process_packet(msg.attributes.to_json).success?).to be == true
    expect(messages(peer).last.fetch('type')).to be == 'CommandResponse'
  end

  it 'starts unforced and releases to the current input after the specified milliseconds' do
    now = 100.0
    mock(Async::Clock).replace(:now) { now }
    expect(status).to be == %w[00 00]
    force('True', 'True', duration: '250')
    now += 0.249
    expect(status).to be == %w[10 10]
    now = 100.25
    expect(status).to be == %w[00 00]
    force('True', 'False', duration: '10')
    force('True', 'False')
    site.find_component('D1').value = true
    now += 1
    expect(status).to be == %w[00 10]
    force('False', 'False', duration: '40')
    expect(status).to be == %w[10 00]
  end

  %w[1.2.1 1.3.0].each do |version|
    it "builds a detector command for the negotiated TLC #{version}" do
      local = build_site_proxy(core_version: '3.3.0', accepted_sxls: [{ 'name' => 'tlc', 'version' => version }],
                               site_settings: { 'security_codes' => { '2' => '2222' } })
      local.build_sxl_interfaces
      interface = local.tlc
      sent = []
      mock(interface).replace(:send_command_and_collect) { |items, **| sent << items }
      interface.force_detector_logic('D1', status: true, mode: true, within: 1)
      argument = sent.last.find { |item| item['n'] == 'duration' }
      if version == '1.3.0'
        expect(argument.fetch('v')).to be == 0
        interface.force_detector_logic('D1', status: true, mode: true, within: 1, duration: 250)
        expect(sent.last.find { |item| item['n'] == 'duration' }.fetch('v')).to be == 250
      else
        expect(argument).to be_nil
        result = interface.force_detector_logic('D1', status: true, mode: true, within: 1, duration: 250)
        expect(result.failure.code).to be == :unsupported
        expect(sent.size).to be == 1
      end
    end
  end
end
