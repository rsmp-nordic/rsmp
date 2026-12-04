require_relative '../../support/proxy_helper'

describe 'TLC restart commands' do
  include ProxyHelper

  let(:site) do
    RSMP::TLC::TrafficControllerSite.new(
      site_settings: { 'core_version' => '3.2.2', 'sxls' => { 'tlc' => '1.2.1' },
                       'security_codes' => { '2' => '4321' } }, log_settings: { 'active' => false }
    )
  end

  def peer(protocol = ProxyHelper::CapturingProtocol.new)
    proxy = build_supervisor_proxy(site, core_version: '3.2.2', protocol: protocol)
    proxy.build_sxl_interfaces
    proxy
  end

  def restart_packet
    RSMP::CommandRequest.new('cId' => site.main.c_id, 'ntsOId' => '', 'xNId' => '',
                             'arg' => RSMP::CommandList.new('M0004', 'setRestart', status: 'True', securityCode: '4321').to_a)
                        .attributes.to_json
  end

  it 'allows a local restart command without a network response' do
    site.main.handle_command('M0004', { 'securityCode' => '4321' })
    expect(site.wait_for_termination.value!.reason).to be == :restart
  end

  [true, false].each do |success|
    it "ties a restart to its own command response (write succeeds: #{success})" do
      events = []
      site.define_singleton_method(:restart) { events << :restart }
      gate = Async::Promise.new
      protocol = ProxyHelper::CapturingProtocol.new do |line|
        next unless JSON.parse(line)['type'] == 'CommandResponse'

        events << :writing
        gate.wait
        raise IOError unless success

        events << :written
      end
      requester = peer(protocol)
      other = peer
      request = Async { requester.process_packet(restart_packet) }
      expect(events).to be == [:writing]
      ack = RSMP::MessageAck.new('oMId' => RSMP::Message.make_m_id)
      expect(other.process_packet(ack.attributes.to_json).success?).to be == true
      expect(events).to be == [:writing]
      expect(other.process_packet('{').failure?).to be == true
      gate.resolve(true)
      request.wait
      expect(events).to be == (success ? %i[writing written restart] : [:writing])
    ensure
      request&.stop
    end
  end
end
