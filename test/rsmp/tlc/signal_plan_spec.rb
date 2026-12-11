require 'rsmp'

describe RSMP::TLC::SignalPlan do
  def plan(seconds)
    subject.new(number: 1, states: {}, dynamic_bands: {}, cycle_time: seconds)
  end

  it 'updates the original band when plans are loaded through the CLI configuration reader' do
    settings = RSMP::Config.load_file('config/tlc.yaml', type: 'tlc').to_h
    site = RSMP::TLC::TrafficControllerSite.new(site_settings: settings, log_settings: { 'active' => false })
    site.main.handle_m0014('plan' => 1, 'status' => '1-7', 'securityCode' => '2222')
    entries = site.main.get_status('S0023', 'status').first.split(',')
    expect(entries.select { |item| item.start_with?('1-1-') }).to be == ['1-1-7']
    expect(site.signal_plans.fetch(1).get_band('1')).to be == 7
  end

  it 'rejects duplicate numeric identities instead of discarding a configured band' do
    expect do
      subject.new(number: 1, states: {}, cycle_time: 5, dynamic_bands: { '1' => 0, '01' => 7 })
    end.to raise_exception(RSMP::ConfigurationError, message: be =~ /Duplicate dynamic band 1/)
  end

  it 'requires a positive whole cycle time in configuration, construction and mutation' do
    active = plan(1)
    [-1, 0, 1.5].each do |seconds|
      settings = { 'signal_plans' => { '1' => { 'cycle_time' => seconds } } }
      expect { RSMP::Config.validate(settings, type: 'tlc') }.to raise_exception(RSMP::ConfigurationError)
      expect { plan(seconds) }.to raise_exception(ArgumentError)
      expect { active.cycle_time = seconds }.to raise_exception(ArgumentError)
      expect(active.cycle_time).to be == 1
    end
    active.cycle_time = 255
    expect(active.cycle_time).to be == 255
  end
end
