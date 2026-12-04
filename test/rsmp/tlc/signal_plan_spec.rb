require 'rsmp'

describe RSMP::TLC::SignalPlan do
  def plan(seconds)
    subject.new(number: 1, states: {}, dynamic_bands: {}, cycle_time: seconds)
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
