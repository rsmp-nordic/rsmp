require 'base64'
require 'digest'

module RSMP
  module TLC
    module Modules
      # System-level commands and status for traffic controllers
      # Handles restart, emergency routes, security, clock, version, and configuration
      module System
        TrafficConfiguration = Data.define(:checksum, :encoded, :timestamp)

        def clock
          node.clock
        end

        # M0004 - Restart traffic light controller
        def handle_m0004(arg, _options = {})
          @node.verify_security_code 2, arg['securityCode']
          return yield @node.method(:restart) if block_given?

          @node.restart
        end

        # M0103 - Set security code
        def handle_m0103(arg, _options = {})
          @node.change_security_code security_level(arg), arg['oldSecurityCode'], arg['newSecurityCode']
        end

        def security_level(arg)
          { 'Level1' => 1, 'Level2' => 2 }.fetch(arg['status']) { raise MessageRejected, 'Unknown security level' }
        end

        # M0104 - Set clock
        def handle_m0104(arg, _options = {})
          @node.verify_security_code 1, arg['securityCode']
          time = command_time(arg)
          clock.set time
          log "Clock set to #{time}, (adjustment is #{clock.adjustment}s)", level: :info
        end

        def command_time(arg)
          Time.new(
            arg['year'],
            arg['month'],
            arg['day'],
            arg['hour'],
            arg['minute'],
            arg['second'],
            'UTC'
          )
        rescue ArgumentError => e
          raise MessageRejected, e.message
        end

        # S0005 - Traffic controller starting
        def handle_s0005(_status_code, status_name = nil, _options = {})
          case status_name
          when 'status'
            TrafficControllerSite.make_status @startup_sequence.active?
          when 'statusByIntersection' # from sxl 1.2.0
            TrafficControllerSite.make_status([{ 'intersection' => '1', 'startup' => @startup_sequence.active? }])
          end
        end

        # S0095 - Version information
        def handle_s0095(_status_code, status_name = nil, _options = {})
          case status_name
          when 'status'
            TrafficControllerSite.make_status RSMP::VERSION
          end
        end

        # S0091 - Operator logged in/out OP-panel
        def handle_s0091(_status_code, status_name = nil, options = {})
          if RSMP::Proxy.version_meets_requirement?(options[:sxl_version], '>=1.1.0')
            case status_name
            when 'user'
              TrafficControllerSite.make_status 0
            end
          else
            case status_name
            when 'user'
              TrafficControllerSite.make_status 'nobody'
            when 'status'
              TrafficControllerSite.make_status 'logout'
            end
          end
        end

        # S0092 - Operator logged in/out web-interface
        def handle_s0092(_status_code, status_name = nil, options = {})
          if RSMP::Proxy.version_meets_requirement?(options[:sxl_version], '>=1.1.0')
            case status_name
            when 'user'
              TrafficControllerSite.make_status 0
            end
          else
            case status_name
            when 'user'
              TrafficControllerSite.make_status 'nobody'
            when 'status'
              TrafficControllerSite.make_status 'logout'
            end
          end
        end

        def datetime_components
          {
            'year' => [4, :year],
            'month' => [2, :month],
            'day' => [2, :day],
            'hour' => [2, :hour],
            'minute' => [2, :min],
            'second' => [2, :sec]
          }
        end

        # S0096 - Current date and time
        def handle_s0096(_status_code, status_name = nil, _options = {})
          component = datetime_components[status_name]
          return nil unless component

          width, method = component
          now = clock.now
          TrafficControllerSite.make_status format_datetime_component(now.send(method), width)
        end

        private

        def format_datetime_component(value, width)
          value.to_s.rjust(width, '0')
        end

        # S0097 - Configuration checksum
        def handle_s0097(_status_code, status_name = nil, _options = {})
          case status_name
          when 'checksum'
            TrafficControllerSite.make_status traffic_configuration.checksum
          when 'timestamp'
            TrafficControllerSite.make_status traffic_configuration.timestamp
          end
        end

        # S0098 - Configuration data
        def handle_s0098(_status_code, status_name = nil, _options = {})
          case status_name
          when 'config'
            TrafficControllerSite.make_status traffic_configuration.encoded
          when 'timestamp'
            TrafficControllerSite.make_status traffic_configuration.timestamp
          when 'version'
            TrafficControllerSite.make_status traffic_configuration.checksum
          end
        end

        def traffic_configuration
          bytes = JSON.generate(traffic_parameters)
          checksum = Digest::SHA256.hexdigest(bytes)
          return @traffic_configuration if @traffic_configuration&.checksum == checksum

          encoded = Base64.strict_encode64(bytes).freeze
          @traffic_configuration = TrafficConfiguration.new(checksum.freeze, encoded, clock.to_s.freeze)
        end

        def traffic_parameters
          settings = node.site_settings.slice('components', 'inputs', 'startup_sequence')
          settings['signal_plans'] = @plans.transform_values(&:traffic_parameters)
          settings['week_time_table'] = @schedule.week_status
          settings['day_time_table'] = @schedule.switch_status
          settings
        end
      end
    end
  end
end
