require_relative '../../support/proxy_helper'

describe 'TLC command acceptance' do
  include ProxyHelper

  let(:site) do
    RSMP::TLC::TrafficControllerSite.new(
      site_settings: { 'core_version' => '3.3.0', 'sxls' => { 'tlc' => '1.3.0' },
                       'components' => { 'main' => { 'C1' => {} } },
                       'security_codes' => { '2' => '4321' }, 'signal_plans' => { '1' => { 'cycle_time' => 60 } } },
      log_settings: { 'active' => false }
    )
  end

  def peer(&)
    protocol = ProxyHelper::CapturingProtocol.new(&)
    proxy = build_supervisor_proxy(site, core_version: '3.3.0', protocol: protocol,
                                         accepted_sxls: [{ 'name' => 'tlc', 'version' => '1.3.0' }])
    proxy.build_sxl_interfaces
    [proxy, protocol.messages]
  end

  def request(plan: '1', code: '4321', seconds: '45')
    RSMP::CommandRequest.new('cId' => site.main.c_id,
                             'arg' => RSMP::CommandList.new('M0018', 'setCycleTime',
                                                            status: seconds, plan: plan, securityCode: code).to_a)
  end

  def mode_request(position, **)
    args = RSMP::CommandList.new('M0001', 'setValue', status: position, securityCode: '4321', **)
    RSMP::CommandRequest.new('cId' => site.main.c_id, 'arg' => args.to_a).attributes.to_json
  end

  it 'returns one correlated NotAck with the specified security-code reason before changing a plan' do
    proxy, wire = peer
    msg = request(code: '1234')
    proxy.process_packet(msg.attributes.to_json)
    expect(wire.map { |reply| reply.values_at('type', 'rea', 'oMId') }).to be == [['MessageNotAck', 'Incorrect security code', msg.m_id]]
    expect(site.signal_plans.fetch(1).cycle_time).to be == 60
    expect { site.verify_security_code(1, nil) }.to raise_exception(RSMP::MessageRejected, message: be == 'Incorrect security code')
  end

  it 'reverts a timed mode at the specified minute and clears the deadline on an indefinite replacement' do
    proxy, = peer
    now = Time.utc(2025)
    mock(site.clock).replace(:now) { now }
    expect(proxy.process_packet(mode_request('Dark', timeout: '1', intersection: '0')).success?).to be == true
    site.timer(now + 59)
    expect(site.main.dark?).to be == true
    site.timer(now + 60)
    expect(site.main.normal_control?).to be == true
    expect(proxy.process_packet(mode_request('Dark', intersection: '1')).success?).to be == true
    expect(site.main.dark?).to be == true
    [{ timeout: '0' }, {}].each do |indefinite|
      proxy.process_packet(mode_request('Dark', timeout: '1'))
      expect(proxy.process_packet(mode_request('YellowFlash', **indefinite)).success?).to be == true
      site.timer(now + 120)
      expect(site.main.yellow_flash?).to be == true
    end
  end

  it 'rejects an unsupported intersection before changing the controller mode' do
    proxy, wire = peer
    expect(proxy.process_packet(mode_request('Dark', intersection: '2')).failure?).to be == true
    expect(wire.map { |item| item['type'] }).to be == ['MessageNotAck']
    expect(site.main.normal_control?).to be == true
  end

  [{ code: '0000' }, { plan: '2' }, { seconds: '0' }, { seconds: '256' }].each do |arguments|
    it "rejects invalid command arguments once (#{arguments})" do
      proxy, wire = peer
      message = request(**arguments)
      expect(proxy.process_packet(message.attributes.to_json).failure?).to be == true
      expect(wire.map { |item| item['type'] }).to be == ['MessageNotAck']
      expect(wire.first['oMId']).to be == message.m_id
      expect(site.signal_plans[1].cycle_time).to be == 60
    end
  end

  it 'acknowledges before changing the plan and responds after execution' do
    observed = []
    proxy, = peer { |line| observed << [JSON.parse(line)['type'], site.signal_plans[1].cycle_time] }
    expect(proxy.process_packet(request.attributes.to_json).success?).to be == true
    expect(observed).to be == [['MessageAck', 60], ['CommandResponse', 45]]
  end

  [RSMP::MessageRejected, Async::TimeoutError].each do |error|
    it "returns unknown values when execution raises #{error} after acceptance" do
      proxy, wire = peer
      site.signal_plans[1].define_singleton_method(:cycle_time=) { |_value| raise error, 'Plan unavailable' }
      proxy.process_packet(request.attributes.to_json)
      expect(wire.map { |item| item['type'] }).to be == %w[MessageAck CommandResponse]
      expect(wire.last.fetch('rvs').map { |item| item.values_at('age', 'v') }.uniq).to be == [['unknown', nil]]
    end
  end

  it 'leaves the plan untouched when the acknowledgement cannot be sent' do
    proxy, wire = peer { |_line| raise IOError }
    proxy.process_packet(request.attributes.to_json)
    expect(wire.map { |item| item['type'] }).to be == ['MessageAck']
    expect(site.signal_plans[1].cycle_time).to be == 60
  end

  it 'reports unknown values on an implementation error and surfaces the original exception locally' do
    proxy, wire = peer
    site.main.define_singleton_method(:handle_command) { |*| raise 'component failure' }
    expect { proxy.process_packet(request.attributes.to_json) }.to raise_exception(RuntimeError, message: be == 'component failure')
    expect(wire.map { |item| item['type'] }).to be == %w[MessageAck CommandResponse]
    expect(wire.last.fetch('rvs').map { |item| item['age'] }.uniq).to be == ['unknown']
  end

  it 'only runs deferred actions belonging to a successful command' do
    actions = []
    site.main.define_singleton_method(:handle_command) do |_code, _args, &after_response|
      after_response.call(-> { actions << :ran })
      raise RSMP::MessageRejected, 'Command failed'
    end
    proxy, wire = peer
    proxy.process_packet(request.attributes.to_json)
    expect(wire.map { |item| item['type'] }).to be == %w[MessageAck CommandResponse]
    expect(actions).to be == []
  end

  it 'surfaces errors from deferred actions locally once the response is on the wire' do
    site.main.define_singleton_method(:handle_command) do |_code, _args, &after_response|
      after_response.call(-> { raise RSMP::MessageRejected, 'Deferred action failed' })
    end
    proxy, wire = peer
    expect { proxy.process_packet(request.attributes.to_json) }.to raise_exception(RSMP::Error, message: be =~ /Deferred action failed/)
    expect(wire.map { |item| item['type'] }).to be == %w[MessageAck CommandResponse]
  end
end
