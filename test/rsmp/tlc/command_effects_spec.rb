require_relative '../../support/proxy_helper'

describe 'TLC command effects' do
  include ProxyHelper

  let(:site) do
    settings = { 'core_version' => '3.3.0', 'sxls' => { 'tlc' => '1.3.0' },
                 'components' => { 'main' => { 'C1' => {} }, 'signal_group' => { 'G1' => {} } },
                 'security_codes' => { '2' => '4321' },
                 'signal_plans' => { '1' => { 'cycle_time' => 60, 'dynamic_bands' => { '1' => 2, '2' => 3 } },
                                     '2' => { 'cycle_time' => 45 } } }
    RSMP::TLC::TrafficControllerSite.new(site_settings: settings, log_settings: { 'active' => false })
  end
  let(:peer) { build_supervisor_proxy(site, core_version: '3.3.0').tap(&:build_sxl_interfaces) }

  def command(id, code, name, **)
    args = RSMP::CommandList.new(code, name, securityCode: '4321', **)
    message = RSMP::CommandRequest.new('cId' => id, 'arg' => args.to_a)
    peer.process_packet(message.attributes.to_json)
    messages(peer).last
  end

  def read(code, name = 'status')
    message = RSMP::StatusRequest.new('cId' => 'C1', 'sS' => [{ 'sCI' => code, 'n' => name }])
    expect(peer.process_packet(message.attributes.to_json).success?).to be == true
    messages(peer).last.fetch('sS').first.values_at('s', 'q')
  end

  it 'hashes the decoded S0098 download and dates it when a traffic parameter actually changes' do
    before = read('S0098', 'config').first
    timestamp = read('S0097', 'timestamp').first
    bytes = Base64.strict_decode64(before)
    expect(read('S0097', 'checksum').first).to be == Digest::SHA256.hexdigest(bytes)
    expect(JSON.parse(bytes)).not.to have_keys('security_codes', 'supervisors')
    now = site.clock.now + 10
    mock(site.clock).replace(:now) { now }
    expect(read('S0098', 'timestamp').first).to be == timestamp
    expect(read('S0098', 'config').first).to be == before
    command('C1', 'M0015', 'setOffset', plan: '1', status: '9')
    changed_at = RSMP::Clock.to_s(now)
    now += 10
    after = Base64.strict_decode64(read('S0098', 'config').first)
    checksum = Digest::SHA256.hexdigest(after)
    expect(JSON.parse(after).dig('signal_plans', '1', 'offset')).to be == 9
    expect(read('S0097', 'checksum').first).to be == checksum
    expect(read('S0098', 'version').first).to be == checksum
    command('C1', 'M0015', 'setOffset', plan: '1', status: '9')
    %w[S0097 S0098].each { |code| expect(read(code, 'timestamp').first).to be == changed_at }
  end

  it 'replaces only declared bands and rejects an invalid batch without applying any entry' do
    command('C1', 'M0014', 'setCommands', plan: '1', status: '1-8,2-0')
    expect(read('S0023')).to be == %w[1-1-8,1-2-0 recent]
    ['9-0', '2-3x', '1-5', ''].each do |suffix|
      bad = "1-4,#{suffix}"
      expect(command('C1', 'M0014', 'setCommands', plan: '1', status: bad).fetch('type')).to be == 'MessageNotAck'
      expect(read('S0023')).to be == %w[1-1-8,1-2-0 recent]
    end
  end

  it 'applies a plan offset to both S0024 and the running cycle' do
    expect(command('C1', 'M0015', 'setOffset', plan: '1', status: '9').fetch('type')).to be == 'CommandResponse'
    expect(read('S0024')).to be == %w[1-9,2-0 recent]
    site.timer(Time.at(60))
    expect(site.main.cycle_counter).to be == 51
  end

  it 'resumes the local clock schedule when forcing is released, including across a week boundary' do
    monday = Time.local(2025, 1, 6, 8)
    now = monday
    mock(site.clock).replace(:now) { now }
    command('C1', 'M0016', 'setWeekTable', status: '0-1')
    command('C1', 'M0017', 'setTimeTable', status: '1-1-8-0,1-2-10-0')
    expect(read('S0027')).to be == %w[1-1-8-0,1-2-10-0 recent]
    expect(read('S0014')).to be == %w[1 recent]
    command('C1', 'M0002', 'setPlan', status: 'True', timeplan: '1')
    now = monday + 7200
    site.timer(now)
    expect(read('S0014', 'source')).to be == %w[forced recent]
    command('C1', 'M0002', 'setPlan', status: 'False', timeplan: '1')
    expect(read('S0014')).to be == %w[2 recent]
    expect(read('S0014', 'source')).to be == %w[calendar_clock recent]
    site.timer(monday - 60)
    expect(site.main.current_plan.number).to be == 2
    site.timer(monday)
    expect(site.main.current_plan.number).to be == 1
  end

  it 'rejects invalid time table transactions before changing any entry' do
    command('C1', 'M0017', 'setTimeTable', status: '1-1-8-0')
    %w[0-1-8-0 13-1-8-0 1-1-24-0 1-1-8-60 1-15-8-0 invalid].each do |bad|
      expect(command('C1', 'M0017', 'setTimeTable', status: "1-2-8-0,#{bad}").fetch('type')).to be == 'MessageNotAck'
      expect(read('S0027')).to be == %w[1-1-8-0 recent]
    end
  end

  it 'restores the programmed traffic situation when external control is released' do
    command('C1', 'M0003', 'setTrafficSituation', status: 'True', traficsituation: '2')
    expect(read('S0015')).to be == %w[2 recent]
    expect(read('S0015', 'source')).to be == %w[forced recent]
    command('C1', 'M0003', 'setTrafficSituation', status: 'False', traficsituation: '2')
    expect(read('S0015')).to be == %w[1 recent]
    expect(read('S0015', 'source')).to be == %w[startup recent]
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

  it 'reports the most recently activated emergency route still in use' do
    [[1, true, 1], [2, true, 2], [1, true, 2], [3, false, 2], [2, false, 1], [1, false, 0]].each do |id, enabled, expected|
      result = command('C1', 'M0005', 'setEmergency', emergencyroute: id.to_s, status: enabled ? 'True' : 'False')
      expect(result.fetch('type')).to be == 'CommandResponse'
      expect(read('S0006', 'emergencystage')).to be == [expected.to_s, 'recent']
    end
  end
end
