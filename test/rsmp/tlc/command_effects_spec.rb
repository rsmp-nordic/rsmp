require_relative '../../support/proxy_helper'

describe 'TLC command effects' do
  include ProxyHelper

  let(:site) do
    settings = { 'core_version' => '3.3.0', 'sxls' => { 'tlc' => '1.3.0' },
                 'components' => { 'main' => { 'C1' => {} }, 'signal_group' => { 'G1' => {} } },
                 'security_codes' => { '2' => '4321' }, 'signal_plans' => { '1' => { 'cycle_time' => 60 } } }
    RSMP::TLC::TrafficControllerSite.new(site_settings: settings, log_settings: { 'active' => false })
  end
  let(:peer) { build_supervisor_proxy(site, core_version: '3.3.0').tap(&:build_sxl_interfaces) }

  def command(id, code, name, **)
    args = RSMP::CommandList.new(code, name, securityCode: '4321', **)
    message = RSMP::CommandRequest.new('cId' => id, 'arg' => args.to_a)
    peer.process_packet(message.attributes.to_json)
    messages(peer).last
  end

  def read(code)
    message = RSMP::StatusRequest.new('cId' => 'C1', 'sS' => [{ 'sCI' => code, 'n' => 'status' }])
    expect(peer.process_packet(message.attributes.to_json).success?).to be == true
    messages(peer).last.fetch('sS').first.values_at('s', 'q')
  end

  it 'applies a plan offset to both S0024 and the running cycle' do
    expect(command('C1', 'M0015', 'setOffset', plan: '1', status: '9').fetch('type')).to be == 'CommandResponse'
    expect(read('S0024')).to be == %w[1-9 recent]
    site.timer(Time.at(60))
    expect(site.main.cycle_counter).to be == 51
  end

  it 'reads back the week table and rejects invalid changes atomically' do
    command('C1', 'M0016', 'setWeekTable', status: '0-1,2-3')
    expect(read('S0026')).to be == %w[0-1,2-3 recent]
    expect(command('C1', 'M0016', 'setWeekTable', status: '0-2,7-3').fetch('type')).to be == 'MessageNotAck'
    expect(read('S0026')).to be == %w[0-1,2-3 recent]
  end

  [
    ['G1', 'M0010', 'setStart', { status: 'True' }],
    ['G1', 'M0011', 'setStop', { status: 'True' }],
    ['C1', 'M0012', 'setStart', { status: '0,1,0' }],
    ['C1', 'M0020', 'setOutput', { status: 'True', output: '1', outputValue: 'True' }],
    ['C1', 'M0021', 'setLevel', { status: '01-12' }]
  ].each do |id, code, name, args|
    it "reports unknown quality for unimplemented #{code}" do
      reply = command(id, code, name, **args)
      expect(reply.fetch('rvs').map { |item| item.values_at('age', 'v') }.uniq).to be == [['unknown', nil]]
    end
  end

  it 'reports unknown output forcing and loop sensitivity' do
    %w[S0030 S0031].each { |code| expect(read(code)).to be == [nil, 'unknown'] }
  end
end
