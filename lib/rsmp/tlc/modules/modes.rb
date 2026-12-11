module RSMP
  module TLC
    module Modules
      # Operating modes and functional positions for traffic controllers
      # Handles mode switching (NormalControl/YellowFlash/Dark) and control modes
      module Modes
        def reset_modes
          @functional_position = 'NormalControl'
          @functional_position_source = 'startup'
          @previous_functional_position = nil
          @functional_position_timeout = nil

          @booting = false
          @control_mode = 'control'
          @manual_control = false
          @manual_control_source = 'startup'
          @fixed_time_control = false
          @fixed_time_control_source = 'startup'
          @isolated_control = false
          @isolated_control_source = 'startup'
          @all_red = false
          @all_red_source = 'startup'
          @police_key = 0
        end

        def check_functional_position_timeout(now = clock.now)
          return unless @functional_position_timeout
          return unless now >= @functional_position_timeout

          switch_functional_position @previous_functional_position, reverting: true, source: 'calendar_clock'
        end

        def dark?
          @functional_position == 'Dark'
        end

        def yellow_flash?
          @functional_position == 'YellowFlash'
        end

        def normal_control?
          @functional_position == 'NormalControl'
        end

        # M0001 - Set functional position
        def handle_m0001(arg, _options = {})
          @node.verify_security_code 2, arg['securityCode']

          validate_mode_command(arg)
          switch_functional_position arg['status'],
                                     timeout: arg['timeout'].to_i * 60,
                                     source: 'forced'
        end

        def validate_mode_command(arg)
          validate_functional_position(arg['status'])
          return if [0, 1].include?(arg['intersection'].to_i)

          raise MessageRejected, "Unknown intersection #{arg['intersection']}"
        end

        # M0007 - Set fixed time control
        def handle_m0007(arg, _options = {})
          @node.verify_security_code 2, arg['securityCode']
          set_fixed_time_control arg['status'], source: 'forced'
        end

        # M0005 - Enable/disable emergency route
        def handle_m0005(arg, _options = {})
          @node.verify_security_code 2, arg['securityCode']
          route = arg['emergencyroute'].to_i
          if arg['status']
            if @emergency_routes.include?(route)
              log "Emergency route #{route} already enabled", level: :info
            else
              @emergency_routes << route
              log "Enabling emergency route #{route}", level: :info
            end
          elsif @emergency_routes.delete(route)
            log "Disabling emergency route #{route}", level: :info
          else
            log "Emergency route #{route} already disabled", level: :info
          end
        end

        # S0007 - Intersection status
        def handle_s0007(_status_code, status_name = nil, _options = {})
          case status_name
          when 'intersection'
            TrafficControllerSite.make_status @intersection
          when 'status'
            TrafficControllerSite.make_status @functional_position != 'Dark'
          when 'source'
            TrafficControllerSite.make_status @functional_position_source
          end
        end

        # S0008 - Manual control status
        def handle_s0008(_status_code, status_name = nil, _options = {})
          case status_name
          when 'intersection'
            TrafficControllerSite.make_status @intersection
          when 'status'
            TrafficControllerSite.make_status @manual_control
          when 'source'
            TrafficControllerSite.make_status @manual_control_source
          end
        end

        # S0009 - Fixed time control status
        def handle_s0009(_status_code, status_name = nil, _options = {})
          case status_name
          when 'intersection'
            TrafficControllerSite.make_status @intersection
          when 'status'
            TrafficControllerSite.make_status @fixed_time_control
          when 'source'
            TrafficControllerSite.make_status @fixed_time_control_source
          end
        end

        # S0010 - Isolated control status
        def handle_s0010(_status_code, status_name = nil, _options = {})
          case status_name
          when 'intersection'
            TrafficControllerSite.make_status @intersection
          when 'status'
            TrafficControllerSite.make_status @isolated_control
          when 'source'
            TrafficControllerSite.make_status @isolated_control_source
          end
        end

        # S0011 - Yellow flash status
        def handle_s0011(_status_code, status_name = nil, _options = {})
          case status_name
          when 'intersection'
            TrafficControllerSite.make_status @intersection
          when 'status'
            TrafficControllerSite.make_status @functional_position == 'YellowFlash'
          when 'source'
            TrafficControllerSite.make_status @functional_position_source
          end
        end

        # S0012 - All red status
        def handle_s0012(_status_code, status_name = nil, _options = {})
          case status_name
          when 'intersection'
            TrafficControllerSite.make_status @intersection
          when 'status'
            TrafficControllerSite.make_status @all_red
          when 'source'
            TrafficControllerSite.make_status @all_red_source
          end
        end

        # S0013 - Police key status
        def handle_s0013(_status_code, status_name = nil, _options = {})
          case status_name
          when 'intersection'
            TrafficControllerSite.make_status @intersection
          when 'status'
            TrafficControllerSite.make_status @police_key
          end
        end

        # S0020 - Control mode
        def handle_s0020(_status_code, status_name = nil, _options = {})
          case status_name
          when 'intersection'
            TrafficControllerSite.make_status @intersection
          when 'controlmode'
            TrafficControllerSite.make_status @control_mode
          end
        end

        # S0032 - Coordination status
        def handle_s0032(_status_code, status_name = nil, _options = {})
          case status_name
          when 'intersection'
            TrafficControllerSite.make_status @intersection
          when 'status'
            TrafficControllerSite.make_status 'local'
          when 'source'
            TrafficControllerSite.make_status @intersection_source
          end
        end

        # S0006 - Emergency route status (deprecated, use S0035)
        def handle_s0006(_status_code, status_name = nil, options = {})
          version = options[:sxl_version] || @node.sxls.find { |sxl| sxl['name'] == 'tlc' }&.fetch('version')
          if Schema.version_meets_requirement?(version, '>=1.2.0')
            log 'S0006 is deprecated, use S0035 instead.', level: :warning
          end
          case status_name
          when 'status'
            TrafficControllerSite.make_status @emergency_routes.any?
          when 'emergencystage'
            return TrafficControllerSite.make_status(@emergency_routes.last) unless @emergency_routes.empty?
            return TrafficControllerSite.make_status(0) if Schema.version_meets_requirement?(version, '>=1.1.0')

            TrafficControllerSite.make_status(nil, 'unknown')
          end
        end

        # S0035 - Emergency routes (replaces S0006)
        def handle_s0035(_status_code, status_name = nil, _options = {})
          case status_name
          when 'emergencyroutes'
            list = @emergency_routes.sort.map { |route| { 'id' => route.to_s } }
            TrafficControllerSite.make_status list
          end
        end

        def set_fixed_time_control(status, source:)
          @fixed_time_control = status
          @fixed_time_control_source = source
        end

        def validate_functional_position(mode)
          return if %w[NormalControl YellowFlash Dark].include?(mode)

          raise MessageRejected, "Invalid functional position #{mode.inspect}, use NormalControl, YellowFlash or Dark"
        end

        def switch_functional_position(mode, source:, timeout: nil, reverting: false)
          validate_functional_position(mode)
          if reverting
            log "Reverting to functional position #{mode} after timeout", level: :info
          elsif timeout&.positive?
            log "Switching to functional position #{mode} with timeout #{(timeout / 60).round(1)}min", level: :info
          else
            log "Switching to functional position #{mode}", level: :info
          end
          previous = @functional_position
          update_startup_sequence(mode)
          @functional_position_timeout = timeout&.positive? ? clock.now + timeout : nil
          @previous_functional_position = @functional_position_timeout && previous
          @functional_position = mode
          @functional_position_source = source
          update_signal_groups(clock.now)
          mode
        end
      end
    end
  end
end
