module RSMP
  module TLC
    # Detector logic component for the TLC.
    class DetectorLogic < Component
      include Modules::CommandValidation

      attr_writer :value

      def initialize(node:, id:, type: nil, name: nil)
        super(node: node, id: id, type: type, name: name, grouped: false)
        @value = false
        @forced_value = nil
        @release_at = nil
      end

      def forced?
        if @release_at && Async::Clock.now >= @release_at
          @forced_value = nil
          @release_at = nil
        end
        !@forced_value.nil?
      end
      alias forced forced?

      def value
        forced? ? @forced_value : @value
      end

      def get_status(code, name = nil, _options = {})
        case code
        when 'S0201', 'S0202', 'S0203', 'S0204'
          send("handle_#{code.downcase}", code, name)
        else
          raise InvalidMessage, "unknown status code #{code}"
        end
      end

      def handle_s0201(_status_code, status_name = nil, _options = {})
        case status_name
        when 'starttime'
          TrafficControllerSite.make_status @node.clock.to_s
        when 'vehicles'
          TrafficControllerSite.make_status 0
        end
      end

      def handle_s0202(_status_code, status_name = nil, _options = {})
        case status_name
        when 'starttime'
          TrafficControllerSite.make_status @node.clock.to_s
        when 'speed'
          TrafficControllerSite.make_status 0
        end
      end

      def handle_s0203(_status_code, status_name = nil, _options = {})
        case status_name
        when 'starttime'
          TrafficControllerSite.make_status @node.clock.to_s
        when 'occupancy'
          TrafficControllerSite.make_status 0
        end
      end

      def handle_s0204(_status_code, status_name = nil, _options = {})
        case status_name
        when 'starttime'
          TrafficControllerSite.make_status @node.clock.to_s
        when 'P', 'PS', 'L', 'LS', 'B', 'SP', 'MC', 'C', 'F'
          TrafficControllerSite.make_status 0
        end
      end

      def handle_command(command_code, arg, _options = {})
        case command_code
        when 'M0008'
          handle_m0008 arg
        else
          raise UnknownCommand, "Unknown command #{command_code}"
        end
      end

      def handle_m0008(arg, _options = {})
        @node.verify_security_code 2, arg['securityCode']
        force_detector_logic(arg['status'], arg['mode'], duration: arg['duration'].to_i)
        arg
      end

      def force_detector_logic(forced, value, duration: 0)
        @forced_value = forced ? value : nil
        @release_at = forced && duration.positive? ? Async::Clock.now + (duration / 1000.0) : nil
        log(forced ? "Forcing to #{value}" : 'Releasing', level: :info)
      end
    end
  end
end
