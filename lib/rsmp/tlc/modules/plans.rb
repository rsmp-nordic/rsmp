module RSMP
  module TLC
    module Modules
      # Time plans, traffic situations, and scheduling management
      # Handles time plan selection, dynamic bands, schedules, and cycle times
      module Plans
        def current_plan
          # TODO: plan 0 should means use time table
          return unless @plans

          @plans[plan] || @plans.values.first
        end

        def validate_plan_command(code, arguments)
          case code
          when 'M0002'
            find_plan(arguments['timeplan']) if arguments['status'] && arguments['timeplan'].to_i.nonzero?
          when 'M0014', 'M0015' then find_plan(arguments['plan'])
          when 'M0016' then week_table_entries(arguments)
          when 'M0017' then timetable_entries(arguments)
          when 'M0018' then cycle_time_change(arguments)
          when 'M0023' then dynamic_bands_timeout(arguments)
          end
        end

        # M0002 - Set current time plan
        def handle_m0002(arg, _options = {})
          @node.verify_security_code 2, arg['securityCode']
          if arg['status']
            switch_plan arg['timeplan'], source: 'forced'
          else
            switch_plan 0, source: 'startup' # TODO: use clock/calender
          end
        end

        # M0003 - Set traffic situation
        def handle_m0003(arg, _options = {})
          @node.verify_security_code 2, arg['securityCode']
          switch_traffic_situation arg['traficsituation']
        end

        def find_plan(plan_nr)
          plan = @plans[plan_nr.to_i]
          raise InvalidMessage, "unknown signal plan #{plan_nr}, known only [#{@plans.keys.join(', ')}]" unless plan

          plan
        end

        def switch_plan(plan, source:)
          plan_nr = plan.to_i
          if plan_nr.zero?
            log 'Switching to plan selection by time table', level: :info
          else
            find_plan plan_nr
            log "Switching to plan #{plan_nr}", level: :info
          end
          @plan = plan_nr
          @plan_source = source
        end

        def switch_traffic_situation(situation)
          @traffic_situation = situation.to_i
          @traffic_situation_source = 'forced'
        end

        # M0014 - Set dynamic bands
        def handle_m0014(arg, _options = {})
          @node.verify_security_code 2, arg['securityCode']
          plan = find_plan arg['plan']
          status_items(arg['status']).each do |item|
            matched = /(\d+)-(\d+)/.match item
            band = matched[1].to_i
            value = matched[2].to_i
            log "Set plan #{arg['plan']} dynamic band #{band} to #{value}", level: :info
            plan.set_band band, value
          end
        end

        # M0015 - Set offset time
        def handle_m0015(arg, _options = {})
          @node.verify_security_code 2, arg['securityCode']
          find_plan(arg['plan']).offset = arg.fetch('status').to_i
        end

        # M0016 - Set week time table
        def handle_m0016(arg, _options = {})
          @node.verify_security_code 2, arg['securityCode']
          @week_time_table.merge!(week_table_entries(arg))
        end

        def week_table_entries(arg)
          status_items(arg.fetch('status')).each_with_object({}) do |item, entries|
            match = /\A([0-6])-(\d{1,2})\z/.match(item)
            raise InvalidMessage, "Invalid week table entry #{item}" unless match && match[2].to_i.between?(1, 12)

            day, table = match.captures.map(&:to_i)
            raise InvalidMessage, "Duplicate day #{day}" if entries.key?(day)

            entries[day] = table
          end
        end

        # M0017 - Set time tables
        def handle_m0017(arg, _options = {})
          @node.verify_security_code 2, arg['securityCode']
          @day_time_table.merge!(timetable_entries(arg))
        end

        def timetable_entries(arg)
          status_items(arg['status']).to_h do |item|
            nr, plan, hour, min = item.split('-').map(&:to_i)
            raise InvalidMessage, "time table id must be between 0 and 12, got #{nr}" unless nr&.between?(0, 12)

            [nr, { plan: plan, hour: hour, min: min }]
          end
        end

        # M0018 - Set cycle time
        def handle_m0018(arg, _options = {})
          @node.verify_security_code 2, arg['securityCode']
          plan, cycle_time = cycle_time_change(arg)
          plan.cycle_time = cycle_time
          log "Set plan #{plan.number} cycle time to #{cycle_time}", level: :info
        end

        def cycle_time_change(arg)
          nr = arg['plan'].to_i
          plan = @plans[nr]
          raise RSMP::MessageRejected, "Plan '#{nr}' not found" unless plan

          seconds = Integer(arg['status'].to_s, 10, exception: false)
          raise MessageRejected, 'Cycle time must be between 1 and 255 seconds' unless seconds&.between?(1, 255)

          [plan, seconds]
        end

        # M0023 - Dynamic bands timeout
        def handle_m0023(arg, _options = {})
          @node.verify_security_code 2, arg['securityCode']
          return if dynamic_bands_timeout(arg).zero?

          raise UnknownCommand, 'The TLC simulator has no designated fallback plan for dynamic bands'
        end

        def dynamic_bands_timeout(arg)
          timeout = arg['status'].to_i
          return timeout if timeout.between?(0, 65_535)

          raise MessageRejected, "Timeout must be in the range 0-65535, got #{timeout}"
        end

        def handle_s0034(_status_code, _status_name = nil, _options = {})
          TrafficControllerSite.make_status 0
        end

        def status_items(status)
          status.is_a?(Array) ? status : status.split(',')
        end

        # S0014 - Current signal program
        def handle_s0014(_status_code, status_name = nil, _options = {})
          case status_name
          when 'status'
            TrafficControllerSite.make_status @plan
          when 'source'
            TrafficControllerSite.make_status @plan_source
          end
        end

        # S0015 - Current traffic situation
        def handle_s0015(_status_code, status_name = nil, _options = {})
          case status_name
          when 'status'
            TrafficControllerSite.make_status @traffic_situation
          when 'source'
            TrafficControllerSite.make_status @traffic_situation_source
          end
        end

        # S0018 - Number of time plans
        def handle_s0018(_status_code, status_name = nil, _options = {})
          case status_name
          when 'number'
            TrafficControllerSite.make_status @plans.size
          end
        end

        # S0019 - Number of traffic situations
        def handle_s0019(_status_code, status_name = nil, _options = {})
          case status_name
          when 'number'
            TrafficControllerSite.make_status @num_traffic_situations
          end
        end

        # S0022 - List of time plans
        def handle_s0022(_status_code, status_name = nil, _options = {})
          case status_name
          when 'status'
            TrafficControllerSite.make_status @plans.keys.join(',')
          end
        end

        # S0023 - Dynamic bands
        def handle_s0023(_status_code, status_name = nil, _options = {})
          case status_name
          when 'status'
            dynamic_bands = @plans.map { |_nr, plan| plan.dynamic_bands_string }
            str = dynamic_bands.compact.join(',')
            TrafficControllerSite.make_status str
          end
        end

        # S0024 - Offset times
        def handle_s0024(_status_code, status_name = nil, _options = {})
          case status_name
          when 'status'
            return [nil, 'unknown'] if @plans.empty?

            offsets = @plans.values.sort_by(&:number).map { |plan| "#{plan.number}-#{plan.offset}" }
            TrafficControllerSite.make_status offsets.join(',')
          end
        end

        # S0026 - Week time table
        def handle_s0026(_status_code, status_name = nil, _options = {})
          case status_name
          when 'status'
            return [nil, 'unknown'] if @week_time_table.empty?

            TrafficControllerSite.make_status @week_time_table.sort.map { |day, table| "#{day}-#{table}" }.join(',')
          end
        end

        # S0027 - Time tables
        def handle_s0027(_status_code, status_name = nil, _options = {})
          case status_name
          when 'status'
            status = @day_time_table.map do |i, item|
              "#{i}-#{item[:plan]}-#{item[:hour]}-#{item[:min]}"
            end.join(',')
            TrafficControllerSite.make_status status
          end
        end

        # S0028 - Cycle time
        def handle_s0028(_status_code, status_name = nil, _options = {})
          case status_name
          when 'status'
            times = @plans.map do |_nr, plan|
              "#{format('%02d', plan.number)}-#{format('%02d', plan.cycle_time)}"
            end.join(',')
            TrafficControllerSite.make_status times
          end
        end
      end
    end
  end
end
