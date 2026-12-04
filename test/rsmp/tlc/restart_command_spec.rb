require 'rsmp/cli'
require_relative '../../support/listener_helper'
require_relative '../../support/proxy_helper'

describe 'TLC restart commands' do
  include ProxyHelper
  include ListenerHelper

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

  it 'clears active alarms on reset without replaying the input command that raised them' do
    settings = {
      'supervisors' => [], 'security_codes' => { '2' => '4321' },
      'inputs' => { 'programming' => { '1' => { 'raise_alarm' => 'A0001' } } }
    }
    site = RSMP::TLC::TrafficControllerSite.new(site_settings: settings, log_settings: { 'active' => false })
    site.main.handle_command('M0006', { 'securityCode' => '4321', 'input' => 1, 'status' => true })
    expect(site.main.get_alarm_state('A0001').active).to be == true
    site.main.handle_command('M0004', { 'securityCode' => '4321', 'status' => true })
    expect(site.main.get_alarm_state('A0001').active).to be == false
    expect(site.main.get_status('S0003', 'inputstatus')).to be == %w[10000000 recent]
  end

  it 'retains a changed security code and cycle time through a CLI equipment restart' do
    settings = { 'site_id' => 'TLC1', 'core_version' => '3.3.0', 'sxls' => { 'tlc' => '1.3.0' },
                 'security_codes' => { '2' => '4321' }, 'signal_plans' => { '1' => { 'cycle_time' => 60 } },
                 'supervisors' => [{ 'ip' => '127.0.0.1', 'port' => listener_port }],
                 'message_buffer' => { 'directory' => ':memory:' } }
    remote = { 'components' => { 'main' => { 'C1' => {} } }, 'security_codes' => { '2' => '4321' } }
    supervisor = RSMP::Supervisor.new(supervisor_settings: { 'sites' => { 'TLC1' => remote } },
                                      log_settings: { 'active' => false }, listen_endpoint: listener)
    supervisor.start
    fixture = Async { RSMP::CLI.new.send(:run_site, RSMP::TLC::TrafficControllerSite, settings, { 'active' => false }) }
    peer = supervisor.wait_for_site!('TLC1', timeout: 5)
    peer.wait_for_state!(:ready, timeout: 5)
    peer.tlc.set_cycle_time!(plan: 1, cycle_time: 75, within: 5)
    peer.tlc.set_security_code!(level: 'Level2', old_code: '4321', new_code: '5678', within: 5)
    next_session = Async do
      peer.wait_for_state!(:disconnected, timeout: 5)
      peer.wait_for_state!(:ready, timeout: 5)
    end
    command = RSMP::CommandList.new('M0004', 'setRestart', status: true, securityCode: '5678')
    peer.send_command_and_collect!(command.to_a, within: 5)
    next_session.wait
    expect(peer.session_id).to be == 2
    expect(peer.tlc.read_cycle_times!).to be == { 1 => 75 }
    expect(peer.tlc.set_security_code(level: 'Level2', old_code: '4321', new_code: 'wrong', within: 5).failure?).to be == true
    expect(peer.tlc.set_security_code(level: 'Level2', old_code: '5678', new_code: '9012', within: 5).success?).to be == true
  ensure
    next_session&.stop
    fixture&.stop
    supervisor&.stop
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
