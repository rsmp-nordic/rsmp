require_relative '../support/proxy_helper'
require 'rsmp'

describe 'Required configuration settings' do
  it 'requires cycle_time for each configured plan' do
    expect do
      RSMP::Config.validate({ 'signal_plans' => { '1' => {} } }, type: 'tlc')
    end.to raise_exception(RSMP::ConfigurationError, message: be =~ /cycle_time/)
  end

  it 'allows plans without states or dynamic bands' do
    options = RSMP::Config.validate({ 'signal_plans' => { '1' => { 'cycle_time' => 60 } } }, type: 'tlc')
    expect(options.to_h.dig('signal_plans', '1', 'cycle_time')).to be == 60
  end

  [nil, {}, { 'A' => {}, 'B' => {} }].each do |main|
    it "rejects invalid main components #{main.inspect}" do
      expect do
        RSMP::Config.validate({ 'components' => { 'main' => main } }, type: 'site')
      end.to raise_exception(RSMP::ConfigurationError, message: be =~ %r{/components/main})
    end
  end

  it 'retains the default main component when only other groups are configured' do
    options = RSMP::Config.validate({ 'components' => { 'signal_group' => { 'G1' => {} } } }, type: 'tlc')
    expect(options.to_h.dig('components', 'main').keys).to be == ['C1']
  end

  [nil, 'all', '3.2.2'].each do |version|
    it "retains the default main component for core_version #{version.inspect}" do
      settings = version ? { 'core_version' => version } : {}
      options = RSMP::Site::Options.new(settings)
      expect(options.to_h['components']).to be == { 'main' => { 'C1' => {} } }
    end
  end

  it 'requires a main component for explicitly configured supervisor components' do
    expect do
      RSMP::Config.validate({ 'sites' => { 'example' => { 'components' => {} } } }, type: 'supervisor')
    end.to raise_exception(RSMP::ConfigurationError, message: be =~ %r{/sites/example/components})
  end

  it 'validates supervisor site settings after inheritance without expanding stored overrides' do
    override = {
      'components' => { 'signal_group' => { 'G1' => {} } },
      'signal_plans' => { '1' => { 'states' => { 'G1' => 'a' } } }
    }
    options = RSMP::Config.validate({
                                      'default' => {
                                        'components' => { 'main' => { 'TC' => {} } },
                                        'signal_plans' => { '1' => { 'cycle_time' => 60 } }
                                      },
                                      'sites' => { 'example' => override }
                                    }, type: 'supervisor')
    expect(options.to_h.dig('sites', 'example')).to be == override
  end

  it 'rejects a new supervisor site plan without an inherited cycle time' do
    expect do
      RSMP::Config.validate({
                              'default' => { 'signal_plans' => { '1' => { 'cycle_time' => 60 } } },
                              'sites' => { 'example' => { 'signal_plans' => { '2' => {} } } }
                            }, type: 'supervisor')
    end.to raise_exception(RSMP::ConfigurationError, message: be =~ %r{/sites/example/signal_plans/2})
  end

  it 'rejects multiple main components produced by inheritance' do
    expect do
      RSMP::Config.validate({
                              'default' => { 'components' => { 'main' => { 'A' => {} } } },
                              'sites' => { 'example' => { 'components' => { 'main' => { 'B' => {} } } } }
                            }, type: 'supervisor')
    end.to raise_exception(RSMP::ConfigurationError, message: be =~ %r{/sites/example/components/main})
  end

  it 'requires the all sentinel or a list of individual IP addresses' do
    ['127.0.0.1', ['host'], ['127.0.0.1/24'], ['999.0.0.1']].each do |ips|
      expect { RSMP::Config.validate({ 'ips' => ips }, type: 'supervisor') }.to raise_exception(RSMP::ConfigurationError)
    end
  end

  it 'matches complete normalized peer addresses' do
    supervisor = RSMP::Supervisor.new(supervisor_settings: { 'ips' => ['127.0.0.12', '2001:0db8::1'] })
    expect { supervisor.authorize_ip('127.0.0.1') }.to raise_exception(RSMP::ConnectionError)
    expect { supervisor.authorize_ip('::ffff:127.0.0.12') }.not.to raise_exception
    expect { supervisor.authorize_ip('2001:db8:0:0:0:0:0:1') }.not.to raise_exception
    expect { RSMP::Supervisor.new(supervisor_settings: { 'ips' => [] }).authorize_ip('::1') }.to raise_exception(RSMP::ConnectionError)
    expect { RSMP::Supervisor.new.authorize_ip('::1') }.not.to raise_exception
  end

  it 'reports the configured site Core version before negotiation' do
    expect(RSMP::Site.new.core_version).to be_nil
    expect(RSMP::Site.new(site_settings: { 'core_version' => '3.2' }).core_version).to be == '3.2'
  end

  it 'identifies the source of configuration and logging errors' do
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'supervisor.yaml')
      File.write(path, { 'default' => { 'core_version' => '3.2.2' } }.to_yaml)
      expect(RSMP::Config.load_file(path, type: 'supervisor').source).to be == path
      [{ 'default' => { 'rsmp_versions' => ['3.2.2'] } }, { 'one_shot' => true }, { 'log' => { 'typo' => true } }].each do |data|
        File.write(path, data.to_yaml)
        expect { RSMP::Config.load_file(path, type: 'supervisor') }.to raise_exception(RSMP::ConfigurationError, message: be(:include?, path))
      end
    end
  end

  it 'requires a port for a server site without supervisor endpoints' do
    expect do
      RSMP::Config.validate({ 'connection_role' => 'server', 'supervisors' => [] }, type: 'site')
    end.to raise_exception(RSMP::ConfigurationError, message: be =~ /port/)
  end

  it 'accepts an explicit server port without supervisor endpoints' do
    options = RSMP::Config.validate({
                                      'connection_role' => 'server', 'supervisors' => [], 'port' => 13_111
                                    }, type: 'site')
    expect(options.to_h['port']).to be == 13_111
  end

  it 'derives a server port from default or explicit supervisor endpoints' do
    options = RSMP::Config.validate({ 'connection_role' => 'server' }, type: 'site')
    expect(options.to_h['port']).to be == 12_111
    options = RSMP::Config.validate({
                                      'connection_role' => 'server', 'supervisors' => [{ 'ip' => '127.0.0.1', 'port' => 13_111 }]
                                    }, type: 'site')
    expect(options.to_h['port']).to be == 13_111
  end

  it 'allows client sites without a listening port or endpoints' do
    options = RSMP::Config.validate({ 'supervisors' => [] }, type: 'site')
    expect(options.to_h['port']).to be_nil
  end

  it 'preserves the explicit validation opt-out' do
    options = RSMP::Site::Options.new({ 'signal_plans' => { '1' => {} } }, validate: false)
    expect(options.to_h['signal_plans']).to be == { '1' => {} }
  end

  it 'initializes a TLC with empty input programming and handles input changes' do
    site = RSMP::TLC::TrafficControllerSite.new(site_settings: { 'inputs' => { 'programming' => {} } })
    site.main.set_input(1, true)
    site.main.set_input(8, true)
    expect(site.main.handle_s0003('S0003', 'inputstatus')).to be == %w[10000001 recent]
    expect { site.main.set_input(0, true) }.to raise_exception(ArgumentError)
    site.main.set_input(1, false)
    site.main.set_input(8, false)
    expect(site.main.handle_s0003('S0003', 'inputstatus')).to be == %w[00000000 recent]
  end

  it 'uses the same inherited settings for outbound endpoints and incoming site lookups' do
    endpoint = { 'ip' => '127.0.0.1', 'port' => 12_198 }
    settings = {
      'connection_role' => 'client',
      'default' => { 'sxls' => { 'tlc' => '1.2.1' }, 'supervisors' => [endpoint] },
      'sites' => { 'A' => { 'core_version' => '3.2.2' },
                   'B' => { 'supervisors' => [endpoint.merge('port' => 12_199)] },
                   'default' => { 'core_version' => '3.3.0' } }
    }
    supervisor = RSMP::Supervisor.new(supervisor_settings: settings)
    supervisor.build_outbound_proxies
    expect(supervisor.proxies.map { |peer| [peer.site_id, peer.port] }).to be == [['A', 12_198], ['B', 12_199]]
    supervisor.proxies.each do |peer|
      peer.setup_site_settings
      expect(peer.site_settings).to be == supervisor.site_id_to_site_setting(peer.site_id)
      expect(peer.site_settings.fetch('sxls')).to be == [{ 'name' => 'tlc', 'version' => '1.2.1' }]
    end
    expect(supervisor.site_id_to_site_setting('A')['core_version']).to be == '3.2.2'
    expect(supervisor.site_id_to_site_setting('B')['core_version']).to be_nil
    expect(supervisor.site_id_to_site_setting('unknown')['core_version']).to be == '3.3.0'
  end

  it 'validates the fallback site override even when the supervisor defaults are valid' do
    settings = { 'sites' => { 'default' => { 'sxls' => { 'tlc' => '8.0.0' } } } }
    expect { RSMP::Supervisor.new(supervisor_settings: settings) }
      .to raise_exception(RSMP::ConfigurationError, message: be =~ /default.*8.0.0/)
  end

  with 'Core 3.3.0 component configuration' do
    include ProxyHelper

    let(:core_version) { '3.3.0' }
    let(:site) do
      build_site(core_version: core_version, 'sxls' => { 'tlc' => '1.3.0' },
                 'components' => { 'device' => { 'a' => {}, 'b' => {} } })
    end

    %w[3.3.0 latest].each do |version|
      it "requires a nonempty site inventory for Core #{version}" do
        [{}, { 'components' => {} }, { 'components' => { 'device' => {} } }, { 'components' => { 'device' => nil } }].each do |settings|
          expect { RSMP::Config.validate(settings.merge('core_version' => version), type: 'site') }
            .to raise_exception(RSMP::ConfigurationError, message: be =~ /at least one site component/)
        end
        site = build_site(core_version: version, 'components' => { 'device' => { 'sensor' => {} } })
        expect(site.components.keys).to be == ['sensor']
      end
    end

    it 'rejects component IDs, types and names that cannot appear in the initial list' do
      [{ 'device' => { 'a/' => {} } }, { 'device' => { 'a' => { 'type' => 'bad type' } } },
       { 'device' => { 'a' => { 'name' => '' } } }].each do |components|
        expect { build_site(core_version: core_version, 'components' => components) }
          .to raise_exception(RSMP::ConfigurationError, message: be =~ /ComponentList/)
      end
    end

    it 'rejects repeated IDs across configured groups on every Core version' do
      components = { 'main' => { 'C1' => {} }, 'device' => { 'C1' => {} } }
      RSMP::Schema.core_versions.each do |version|
        expect { build_site(core_version: version, 'components' => components) }
          .to raise_exception(RSMP::ConfigurationError, message: be =~ /Duplicate component ID.*C1/)
      end
    end

    it 'allows a 3.3-only site without a main component and keeps legacy requirements' do
      expect(site.components.keys).to be == %w[a b]
      expect(site.main).to be_nil
      expect do
        RSMP::Site::Options.new('core_version' => '3.2.2', 'components' => { 'main' => {} })
      end.to raise_exception(RSMP::ConfigurationError)
    end
  end
end
