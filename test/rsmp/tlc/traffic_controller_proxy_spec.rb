describe RSMP::TLC::SupervisorInterface do
  let(:supervisor_settings) do
    {
      'port' => 13_113,
      'default' => {
        'sxls' => { 'tlc' => RSMP::Schema.latest_version(:tlc) },
        'type' => 'tlc',
        'timeouts' => {
          'watchdog' => 0.2,
          'acknowledgement' => 0.2,
          'command_timeout' => 5.0
        }
      },
      'sites' => {
        'TLC001' => { 'sxls' => { 'tlc' => RSMP::Schema.latest_version(:tlc) }, 'type' => 'tlc' }
      }
    }
  end

  let(:connection_proxy) do
    supervisor = RSMP::Supervisor.new(
      supervisor_settings: supervisor_settings,
      log_settings: { 'active' => false }
    )

    proxy = RSMP::SiteProxy.new(
      supervisor: supervisor,
      ip: '127.0.0.1',
      port: 12_345,
      site_id: 'TLC001'
    )
    proxy.instance_variable_set(:@accepted_sxls, [{ 'name' => 'tlc', 'version' => RSMP::Schema.latest_version(:tlc) }])
    proxy.build_sxl_interfaces
    proxy
  end

  let(:proxy) do
    connection_proxy.tlc
  end

  with 'initialize' do
    it 'initializes with nil status values' do
      expect(proxy.current_plan).to be_nil
      expect(proxy.plan_source).to be_nil
      expect(proxy.timeplan).to be_nil
      expect(proxy.functional_position).to be_nil
      expect(proxy.yellow_flash).to be_nil
      expect(proxy.traffic_situation).to be_nil
    end

    it 'retrieves timeouts from supervisor settings, merged with defaults' do
      expected = RSMP::Supervisor::Options.new({}).to_h.dig('default', 'timeouts')
                                          .merge(supervisor_settings['default']['timeouts'])
      expect(proxy.timeouts).to be == expected
    end

    it 'uses the effective per-site timeout for plan reads and reports an unavailable plan' do
      supervisor_settings['sites']['TLC001']['timeouts'] = { 'status_response' => 7, 'command' => 12 }
      interface = proxy
      expect(interface.timeouts.values_at('status_response', 'command')).to be == [7, 12]
      deadlines = []
      message = RSMP::StatusResponse.new('sS' => [{ 'sCI' => 'S0014', 'n' => 'status', 's' => nil, 'q' => 'unknown' }])
      mock(interface).replace(:request_status_and_collect) do |_, within:|
        deadlines << within
        RSMP::Result.success(RSMP::Exchange.new(request: nil, collection: RSMP::Collection.new(messages: [message])))
      end
      expect(interface.read_current_plan.failure.code).to be == :status_unavailable
      expect(deadlines).to be == [7]
    end

    it 'is attached to a SiteProxy connection' do
      expect(connection_proxy).to be_a(RSMP::SiteProxy)
      expect(proxy).to be_a(RSMP::TLC::SupervisorInterface)
    end
  end

  with 'status value storage' do
    def setup_proxy
      main_component = RSMP::ComponentProxy.new(id: 'TLC001', node: connection_proxy, grouped: true)
      connection_proxy.instance_variable_set(:@main, main_component)
      connection_proxy.instance_variable_set(:@state, :connected)
    end

    it 'updates timeplan and plan_source when processing S0014 status updates' do
      setup_proxy
      status_update = RSMP::StatusUpdate.new(
        'mId' => 'abc123',
        'cId' => 'TLC001',
        'sTs' => '2024-01-01T10:00:00.000Z',
        'sS' => [
          { 'sCI' => 'S0014', 'n' => 'status', 's' => '3', 'q' => 'recent' },
          { 'sCI' => 'S0014', 'n' => 'source', 's' => 'forced', 'q' => 'recent' }
        ]
      )

      proxy.process_status_update(status_update)

      expect(proxy.timeplan).to be == 3
      expect(proxy.current_plan).to be == 3
      expect(proxy.plan_source).to be == 'forced'
    end

    it 'caches only recent plan values from the main component in updates and responses' do
      setup_proxy
      message = RSMP::StatusResponse.new('cId' => 'TLC001', 'sTs' => RSMP::Clock.to_s,
                                         'sS' => [{ 'sCI' => 'S0014', 'n' => 'status', 's' => 4, 'q' => 'recent' }])
      proxy.process_message(message)
      expect(proxy.current_plan).to be == 4
      item = message.attributes.fetch('sS').first
      [['old', 2], ['unknown', nil], ['undefined', nil]].each do |quality, value|
        item.merge!('q' => quality, 's' => value)
        proxy.process_message(message)
        expect(proxy.current_plan).to be == 4
      end
      item.merge!('q' => 'recent', 's' => 9)
      message.attributes['cId'] = 'another'
      proxy.process_message(message)
      expect(proxy.current_plan).to be == 4
    end

    it 'caches functional_position from S0007 status updates' do
      setup_proxy
      status_update = RSMP::StatusUpdate.new(
        'mId' => 'abc124',
        'cId' => 'TLC001',
        'sTs' => '2024-01-01T10:00:00.000Z',
        'sS' => [{ 'sCI' => 'S0007', 'n' => 'status', 's' => [true], 'q' => 'recent' }]
      )
      proxy.process_status_update(status_update)
      expect(proxy.functional_position).to be == [true]
    end

    it 'caches yellow_flash from S0011 status updates' do
      setup_proxy
      status_update = RSMP::StatusUpdate.new(
        'mId' => 'abc125',
        'cId' => 'TLC001',
        'sTs' => '2024-01-01T10:00:00.000Z',
        'sS' => [{ 'sCI' => 'S0011', 'n' => 'status', 's' => [true, true], 'q' => 'recent' }]
      )
      proxy.process_status_update(status_update)
      expect(proxy.yellow_flash).to be == [true, true]
    end

    it 'caches traffic_situation from S0015 status updates' do
      setup_proxy
      status_update = RSMP::StatusUpdate.new(
        'mId' => 'abc126',
        'cId' => 'TLC001',
        'sTs' => '2024-01-01T10:00:00.000Z',
        'sS' => [{ 'sCI' => 'S0015', 'n' => 'status', 's' => 3, 'q' => 'recent' }]
      )
      proxy.process_status_update(status_update)
      expect(proxy.traffic_situation).to be == 3
    end

    it 'returns timeplan attributes from main component' do
      setup_proxy
      connection_proxy.instance_variable_get(:@main).instance_variable_set(
        :@statuses, { 'S0014' => { 'status' => { 's' => '2', 'q' => 'recent' } } }
      )
      expect(proxy.timeplan_attributes).to be == { 'status' => { 's' => '2', 'q' => 'recent' } }
    end

    it 'returns empty hash when no main component' do
      connection_proxy.instance_variable_set(:@main, nil)
      expect(proxy.timeplan_attributes).to be == {}
    end
  end

  with 'method functionality' do
    def setup_proxy
      connection_proxy.instance_variable_set(:@main, RSMP::ComponentProxy.new(id: 'TLC001', node: connection_proxy, grouped: true))
    end

    with 'with positional arguments' do
      {
        set_timeplan: [3],
        set_functional_position: ['YellowFlash'],
        set_traffic_situation: [1],
        unset_traffic_situation: [],
        set_fixed_time: ['True'],
        set_inputs: ['00000000'],
        set_week_table: ['0-1,0-1,0-1,0-1,0-1,0-6,0-6'],
        set_day_table: ['0-22:0-0'],
        set_trigger_level: ['1'],
        set_dynamic_bands_timeout: ['20']
      }.each do |method, args|
        it "validates proxy is ready before #{method}" do
          setup_proxy
          result = proxy.send(method, *args, within: 1)
          expect(result.failure?).to be == true
          expect(result.failure.code).to be == :not_ready
        end
      end
    end

    with 'with no arguments' do
      %i[fetch_signal_plan subscribe_to_timeplan].each do |method|
        it "validates proxy is ready before #{method}" do
          setup_proxy
          result = proxy.send(method)
          expect(result.failure?).to be == true
          expect(result.failure.code).to be == :not_ready
        end
      end
    end

    with 'with keyword arguments' do
      {
        set_emergency_route: [{ route: 1, active: true, within: 1 }],
        set_input: [{ input: 1, status: 'True', within: 1 }],
        set_dynamic_bands: [{ plan: 1, status: '1-1', within: 1 }],
        set_offset: [{ plan: 1, offset: 0, within: 1 }],
        set_cycle_time: [{ plan: 1, cycle_time: 6, within: 1 }],
        force_input: [{ input: 1, status: 'True', value: 'True', within: 1 }],
        force_output: [{ output: 1, status: 'True', value: 'True', within: 1 }],
        set_security_code: [{ level: 2, old_code: '0000', new_code: '1111', within: 1 }]
      }.each do |method, kwargs|
        it "validates proxy is ready before #{method}" do
          setup_proxy
          result = proxy.send(method, **kwargs.first)
          expect(result.failure?).to be == true
          expect(result.failure.code).to be == :not_ready
        end
      end
    end

    it 'shares the timeplan command deadline with the confirmation wait' do
      setup_proxy
      connection_proxy.instance_variable_set(:@state, :ready)
      connection_proxy.instance_variable_set(:@site_settings, { 'security_codes' => { 2 => '0000' } })
      proxy.define_singleton_method(:send_command_and_collect) do |_, within:|
        sleep within / 2
        RSMP::Result.success(:exchange)
      end
      proxy.define_singleton_method(:wait_for_status) do |_, _, timeout:|
        RSMP::Result.failure(:timeout, context: { confirmation_timeout: timeout })
      end

      result = proxy.set_timeplan(3, within: 0.1)
      expect(result.failure.code).to be == :timeout
      expect(result.failure.context.fetch(:confirmation_timeout)).to be < 0.075
    end

    it 'validates proxy is ready before wait_for_status' do
      setup_proxy
      result = proxy.wait_for_status('test status', [{ 'sCI' => 'S0014', 'n' => 'status', 's' => '1' }])
      expect(result.failure?).to be == true
      expect(result.failure.code).to be == :not_ready
    end

    it 'validates proxy is ready before force_detector_logic' do
      setup_proxy
      result = proxy.force_detector_logic('DL1', status: 'True', mode: 'True', within: 1)
      expect(result.failure?).to be == true
      expect(result.failure.code).to be == :not_ready
    end

    it 'validates proxy is ready before order_signal_start' do
      setup_proxy
      result = proxy.order_signal_start('SG1', within: 1)
      expect(result.failure.code).to be == :not_ready
    end

    it 'validates proxy is ready before order_signal_stop' do
      setup_proxy
      result = proxy.order_signal_stop('SG1', within: 1)
      expect(result.failure.code).to be == :not_ready
    end

    it 'validates proxy is ready before set_clock' do
      setup_proxy
      result = proxy.set_clock(Time.now, within: 1)
      expect(result.failure.code).to be == :not_ready
    end

    it 'reports a missing default component when setting a time plan' do
      connection_proxy.instance_variable_set(:@main, nil)
      connection_proxy.instance_variable_set(:@state, :ready)

      expect(proxy.set_timeplan(3, within: 1).failure.code).to be == :missing_component
    end

    it 'validates proxy is ready before request_status' do
      setup_proxy
      result = proxy.request_status_and_collect({ S0014: [:status] }, within: 5)
      expect(result.failure?).to be == true
      expect(result.failure.code).to be == :not_ready
    end

    it 'raises OperationError only through a bang API' do
      setup_proxy
      expect do
        proxy.request_status_and_collect!({ S0014: [:status] }, within: 5)
      end.to raise_exception(RSMP::OperationError)
    end
  end

  with 'security_code_for' do
    with 'when security codes are configured with integer keys' do
      it 'returns the code for level 1' do
        connection_proxy.instance_variable_set(:@site_settings, { 'security_codes' => { 1 => 'alpha', 2 => 'beta' } })
        expect(proxy.send(:security_code_for, 1)).to be == 'alpha'
      end

      it 'returns the code for level 2' do
        connection_proxy.instance_variable_set(:@site_settings, { 'security_codes' => { 1 => 'alpha', 2 => 'beta' } })
        expect(proxy.send(:security_code_for, 2)).to be == 'beta'
      end
    end

    with 'when security codes are configured with string keys' do
      it 'returns the code for level 1 (string key fallback)' do
        connection_proxy.instance_variable_set(:@site_settings, { 'security_codes' => { '1' => 'alpha', '2' => 'beta' } })
        expect(proxy.send(:security_code_for, 1)).to be == 'alpha'
      end
    end

    with 'when security code is missing' do
      it 'raises ArgumentError' do
        connection_proxy.instance_variable_set(:@site_settings, { 'security_codes' => {} })
        expect { proxy.send(:security_code_for, 2) }.to raise_exception(ArgumentError, message: be =~ /level 2/)
      end
    end

    with 'when site_settings is nil' do
      it 'raises ArgumentError' do
        connection_proxy.instance_variable_set(:@site_settings, nil)
        expect { proxy.send(:security_code_for, 1) }.to raise_exception(ArgumentError, message: be =~ /level 1/)
      end
    end
  end

  with 'use_soc?' do
    it 'returns false when core_version is nil' do
      connection_proxy.instance_variable_set(:@core_version, nil)
      expect(proxy.send(:use_soc?)).to be == false
    end

    it 'returns false for core version below 3.1.5' do
      connection_proxy.instance_variable_set(:@core_version, '3.1.4')
      expect(proxy.send(:use_soc?)).to be == false
    end

    it 'returns true for core version 3.1.5' do
      connection_proxy.instance_variable_set(:@core_version, '3.1.5')
      expect(proxy.send(:use_soc?)).to be == true
    end

    it 'returns true for core version above 3.1.5' do
      connection_proxy.instance_variable_set(:@core_version, '3.2.0')
      expect(proxy.send(:use_soc?)).to be == true
    end
  end

  with 'functional_position_confirm_status' do
    it 'returns S0011 true status for YellowFlash' do
      result = proxy.send(:functional_position_confirm_status, 'YellowFlash')
      expect(result).to be == [{ 'sCI' => 'S0011', 'n' => 'status', 's' => [true] }]
    end

    it 'returns S0007 false status for Dark' do
      result = proxy.send(:functional_position_confirm_status, 'Dark')
      expect(result).to be == [{ 'sCI' => 'S0007', 'n' => 'status', 's' => [false] }]
    end

    it 'returns S0007, S0011, S0005 for NormalControl' do
      result = proxy.send(:functional_position_confirm_status, 'NormalControl')
      expect(result).to be == [
        { 'sCI' => 'S0007', 'n' => 'status', 's' => [true] },
        { 'sCI' => 'S0011', 'n' => 'status', 's' => [false] },
        { 'sCI' => 'S0005', 'n' => 'status', 's' => false }
      ]
    end

    it 'returns empty array for unknown status' do
      result = proxy.send(:functional_position_confirm_status, 'Unknown')
      expect(result).to be == []
    end
  end
end
