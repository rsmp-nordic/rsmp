require 'timecop'
require_relative '../support/proxy_helper'

describe 'Site watchdog clock synchronization' do
  include ProxyHelper

  def site_with_peers(version, sync:)
    endpoints = %w[primary secondary].map.with_index do |role, i|
      { 'ip' => '127.0.0.1', 'port' => 12_120 + i, 'role' => role }
    end
    site = build_site(core_version: version, 'supervisors' => endpoints, 'sync_clock_from_watchdog' => sync)
    site.proxies.each { |peer| configure_proxy(peer, core_version: version) }
    site
  end

  def receive_watchdog(peer, timestamp)
    message = RSMP::Watchdog.new('wTs' => RSMP::Clock.to_s(timestamp))
    expect(peer.process_packet(message.generate_json).success?).to be == true
    expect(messages(peer).select { |frame| frame['oMId'] == message.m_id }.map { |frame| frame['type'] }).to be == ['MessageAck']
  end

  it 'synchronizes from the first and subsequent primary watchdogs while preserving host time' do
    site = site_with_peers('3.2.2', sync: true)
    primary, secondary = site.proxies
    Timecop.freeze(Time.utc(2025, 1, 1)) do
      host_time = Time.now
      receive_watchdog(primary, host_time + 600)
      expect(site.clock.now).to be == host_time + 600
      receive_watchdog(secondary, host_time - 600)
      expect(site.clock.now).to be == host_time + 600
      receive_watchdog(primary, host_time + 86_400)
      expect(site.clock.now).to be == host_time + 86_400
      expect(Time.now).to be == host_time
    end
  end

  [['3.2.2', false], ['3.3.0', true]].each do |version, enabled|
    it "keeps the site clock on Core #{version} with synchronization #{enabled}" do
      site = site_with_peers(version, sync: enabled)
      receive_watchdog(site.proxies.first, Time.utc(2001))
      expect(site.clock.adjustment).to be == 0
    end
  end
end
