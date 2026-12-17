module RSMP
  module TLC
    module Proxy
      # Command methods for operational control of a remote TLC.
      # Covers functional position, emergency routes, I/O modes, signal group orders, and system settings.
      module System
        # M0103 - Change security code for a given level.
        # Does not use security_code_for since the codes are passed explicitly.
        def set_security_code(level:, old_code:, new_code:, within:)
          readiness = validate_ready 'set security code'
          return readiness if readiness.failure?

          return proxy.missing_component_result unless main

          command_list = [{
            'cCI' => 'M0103',
            'cO' => 'setSecurityCode',
            'n' => 'status',
            'v' => level.to_s
          }, {
            'cCI' => 'M0103',
            'cO' => 'setSecurityCode',
            'n' => 'oldSecurityCode',
            'v' => old_code.to_s
          }, {
            'cCI' => 'M0103',
            'cO' => 'setSecurityCode',
            'n' => 'newSecurityCode',
            'v' => new_code.to_s
          }]
          send_command_and_collect(command_list, within: within)
        end

        def set_security_code!(...)
          set_security_code(...).value!
        end

        # M0104 - Set the clock on the remote TLC. clock must respond to year/month/day/hour/min/sec.
        def set_clock(clock, within:)
          readiness = validate_ready 'set clock'
          return readiness if readiness.failure?

          return proxy.missing_component_result unless main

          send_command_and_collect(clock_command_list(clock), within: within)
        end

        def set_clock!(...)
          set_clock(...).value!
        end

        private

        def clock_command_list(clock)
          security_code = security_code_for(1)
          [
            { 'cCI' => 'M0104', 'cO' => 'setDate', 'n' => 'securityCode', 'v' => security_code.to_s },
            { 'cCI' => 'M0104', 'cO' => 'setDate', 'n' => 'year',
              'v' => command_value('M0104', 'year', clock.year) },
            { 'cCI' => 'M0104', 'cO' => 'setDate', 'n' => 'month',
              'v' => command_value('M0104', 'month', clock.month) },
            { 'cCI' => 'M0104', 'cO' => 'setDate', 'n' => 'day',
              'v' => command_value('M0104', 'day', clock.day) },
            { 'cCI' => 'M0104', 'cO' => 'setDate', 'n' => 'hour',
              'v' => command_value('M0104', 'hour', clock.hour) },
            { 'cCI' => 'M0104', 'cO' => 'setDate', 'n' => 'minute',
              'v' => command_value('M0104', 'minute', clock.min) },
            { 'cCI' => 'M0104', 'cO' => 'setDate', 'n' => 'second',
              'v' => command_value('M0104', 'second', clock.sec) }
          ]
        end
      end
    end
  end
end
