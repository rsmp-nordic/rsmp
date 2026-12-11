module RSMP
  module TLC
    module Proxy
      # Command methods for operational control of a remote TLC.
      # Covers functional position, emergency routes, I/O modes, signal group orders, and system settings.
      module Detectors
        # M0008 - Force detector logic to a given mode and status.
        # component_id must refer to the detector logic component, not main.
        def force_detector_logic(component_id, status:, mode:, within:, duration: 0)
          readiness = validate_ready 'force detector logic'
          return readiness if readiness.failure?

          args = { status: command_value('M0008', 'status', status), mode: command_value('M0008', 'mode', mode),
                   securityCode: security_code_for(2).to_s }
          if Schema.sxl_argument_descriptor(name, sxl_version, :commands, 'M0008', 'duration')
            args[:duration] = command_value('M0008', 'duration', duration)
          elsif integer_value(duration) != 0
            return Result.failure(:unsupported, message: "TLC #{sxl_version} has no detector duration", source: :local)
          end
          list = CommandList.new('M0008', 'setForceDetectorLogic', **args)
          send_command_and_collect(list.to_a, component: component_id, within: within)
        end

        def force_detector_logic!(...)
          force_detector_logic(...).value!
        end

        # M0021 - Set the trigger level for traffic counting.
        def set_trigger_level(status, within:)
          readiness = validate_ready 'set trigger level'
          return readiness if readiness.failure?

          return proxy.missing_component_result unless main

          security_code = security_code_for(2)

          command_list = [{
            'cCI' => 'M0021',
            'cO' => 'setLevel',
            'n' => 'status',
            'v' => command_value('M0021', 'status', status)
          }, {
            'cCI' => 'M0021',
            'cO' => 'setLevel',
            'n' => 'securityCode',
            'v' => security_code.to_s
          }]
          send_command_and_collect(command_list, within: within)
        end

        def set_trigger_level!(...)
          set_trigger_level(...).value!
        end
      end
    end
  end
end
