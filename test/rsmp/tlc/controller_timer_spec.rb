require 'rsmp'

describe RSMP::TLC::TrafficController do
  def site_with_cycle(seconds)
    plans = seconds ? { '1' => { 'cycle_time' => seconds } } : {}
    settings = { 'components' => { 'main' => { 'C1' => {} }, 'signal_group' => { 'G1' => {} } },
                 'signal_plans' => plans, 'startup_sequence' => 'efg' }
    RSMP::TLC::TrafficControllerSite.new(site_settings: settings, log_settings: { 'active' => false })
  end

  it 'reports the active startup sequence and preserves fixed-time control when returning to normal' do
    site = site_with_cycle(1)
    controller = site.main
    elapsed = 0.0
    mock(Async::Clock).replace(:now) { elapsed }
    now = site.clock.now
    controller.set_fixed_time_control(true, source: 'forced')
    controller.switch_functional_position('Dark', source: 'forced')
    expect(controller.functional_position).to be == 'Dark'
    controller.switch_functional_position('NormalControl', source: 'forced')
    site.timer(now)
    expect(controller.functional_position).to be == 'NormalControl'
    expect(controller.get_status('S0005', 'status')).to be == [true, 'recent']
    expect(controller.get_status('S0005', 'statusByIntersection').first).to be == [{ 'intersection' => '1', 'startup' => true }]
    expect(controller.get_status('S0009', 'status')).to be == [true, 'recent']
    expect(site.find_component('G1').state).to be == 'e'
    elapsed += 2
    site.timer(now + 3600)
    expect(site.find_component('G1').state).to be == 'f'
    elapsed += 2
    site.timer(now - 3600)
    expect(controller.get_status('S0005', 'status')).to be == [false, 'recent']
    expect(site.find_component('G1').state).to be == 'a'
  end

  [nil, 1, 5].each do |seconds|
    it "advances controller deadlines with a stationary counter (cycle #{seconds.inspect})" do
      site = site_with_cycle(seconds)
      controller = site.main
      now = Time.utc(2025)
      mock(site.clock).replace(:now) { now }
      elapsed = 0.0
      mock(Async::Clock).replace(:now) { elapsed }
      controller.initiate_startup_sequence
      site.timer(now)
      site.timer(now + 0.1)
      expect(site.find_component('G1').state).to be == 'e'
      controller.handle_m0022('type' => 'new', 'requestId' => 'p1', 'signalGroupId' => 'G1')
      now += 5
      elapsed += 5
      site.timer(now)
      expect(controller.cycle_counter).to be == 0
      expect(controller.startup_sequence.active?).to be == false
      expect(controller.priority_list.first.fetch('s')).to be == 'activated'
      controller.switch_functional_position('Dark', timeout: 2, source: 'forced')
      now += 5
      site.timer(now)
      expect(controller.normal_control?).to be == true
      expect(controller.priority_list.first.fetch('s')).to be == 'stale'
    end
  end
end
