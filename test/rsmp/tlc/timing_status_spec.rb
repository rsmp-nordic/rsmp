require_relative '../../support/proxy_helper'

describe 'TLC timing status' do
  include ProxyHelper

  def peer_for(core, tlc)
    settings = { 'core_version' => core, 'sxls' => { 'tlc' => tlc }, 'security_codes' => { '2' => '4321' },
                 'components' => { 'main' => { 'C1' => {} }, 'signal_group' => { 'G1' => {} } },
                 'signal_plans' => { '1' => { 'cycle_time' => 4, 'states' => { 'G1' => 'aa11' } } } }
    site = RSMP::TLC::TrafficControllerSite.new(site_settings: settings, log_settings: { 'active' => false })
    build_supervisor_proxy(site, core_version: core, accepted_sxls: [{ 'name' => 'tlc', 'version' => tlc }]).tap(&:build_sxl_interfaces)
  end

  def process(peer, message)
    peer.apply_nts_message_attributes(message)
    expect(peer.process_packet(message.attributes.to_json).success?).to be == true
    messages(peer).last
  end

  def read(peer, code, name)
    message = RSMP::StatusRequest.new('cId' => 'C1', 'sS' => [{ 'sCI' => code, 'n' => name }])
    process(peer, message).fetch('sS').first.values_at('s', 'q')
  end

  it 'samples cycle milliseconds at signal changes and retains the sample between changes' do
    peer = peer_for('3.3.0', '1.3.0')
    now = Time.at(100, 125_000).utc
    expect(read(peer, 'S0001', 'millisecond')).to be == [nil, 'unknown']
    peer.site.timer(now)
    expect(read(peer, 'S0001', 'millisecond')).to be == %w[125 recent]
    peer.site.timer(now + 1)
    expect(read(peer, 'S0001', 'millisecond')).to be == %w[125 recent]
    peer.site.timer(now + 2)
    expect(read(peer, 'S0001', 'millisecond')).to be == %w[2125 recent]
  end

  %w[1.1.0 1.2.0 1.2.1 1.3.0].each do |tlc|
    it "reports the disabled fallback timeout and the outcome of each M0023 setting on TLC #{tlc}" do
      peer = peer_for(RSMP::Schema.sxl_catalogue(:tlc, tlc, :meta).fetch('minimum_core_version'), tlc)
      %w[10 0].each do |minutes|
        args = RSMP::CommandList.new('M0023', 'setTimeout', status: minutes, securityCode: '4321')
        reply = process(peer, RSMP::CommandRequest.new('cId' => 'C1', 'arg' => args.to_a))
        expect(reply.fetch('rvs').map { |item| item['age'] }.uniq).to be == [minutes == '0' ? 'recent' : 'unknown']
        expect(read(peer, 'S0034', 'status')).to be == %w[0 recent]
      end
    end
  end
end
