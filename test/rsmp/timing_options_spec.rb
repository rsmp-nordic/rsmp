require_relative '../support/proxy_helper'

describe 'RSMP timing settings' do
  include ProxyHelper

  it 'applies Core timing defaults to both connection roles' do
    settings = [RSMP::Site::Options.new.to_h, RSMP::Supervisor::Options.new.to_h.fetch('default')]
    settings.each do |config|
      expect(config.fetch('intervals').values_at('watchdog', 'reconnect')).to be == [60, 10]
      expect(config.fetch('timeouts').values_at('acknowledgement', 'watchdog')).to be == [30, 120]
    end
  end

  it 'validates interval and timeout bounds at configuration load' do
    { 'intervals' => %w[timer watchdog reconnect], 'timeouts' => %w[connect ready watchdog acknowledgement command command_timeout status_response] }.each do |section, keys|
      keys.each do |key|
        [0, -0.5].each do |invalid|
          settings = { section => { key => invalid } }
          expect { RSMP::Site::Options.new(settings) }.to raise_exception(RSMP::ConfigurationError)
          expect { RSMP::Supervisor::Options.new('sites' => { 'TC1' => settings }) }.to raise_exception(RSMP::ConfigurationError)
        end
      end
    end
    expect { RSMP::Site::Options.new('intervals' => { 'after_connect' => -1 }) }.to raise_exception(RSMP::ConfigurationError)
    expect(RSMP::Site::Options.new('intervals' => { 'after_connect' => 0 }).dig('intervals', 'after_connect')).to be == 0
    settings = YAML.safe_load('intervals: {timer: .inf}')
    expect { RSMP::Site::Options.new(settings) }.to raise_exception(RSMP::ConfigurationError)
  end

  it 'lets YAML disable retries, periodic watchdog sends and watchdog monitoring independently' do
    settings = YAML.safe_load("intervals: {reconnect: false, watchdog: false}\ntimeouts: {watchdog: false}")
    site = build_site(core_version: '3.2.2', **settings)
    proxies = [build_supervisor_proxy(site, core_version: '3.2.2'), build_site_proxy(core_version: '3.2.2', settings: settings)]
    proxies.last.setup_site_settings
    proxies.each do |peer|
      peer.start_watchdog
      expect(peer.reconnect_delay?).to be == false
      peer.watchdog_send_timer(Async::Clock.now)
      expect(messages(peer)).to be == []
      peer.send_watchdog
      expect(messages(peer).map { |message| message['type'] }).to be == ['Watchdog']
      configure_proxy(peer, core_version: '3.2.2', latest_watchdog_received: 0.0)
      expect(peer.check_watchdog_timeout(1_000)).to be_nil
    end
  end
end
