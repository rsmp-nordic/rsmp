module RSMP
  module TLC
    # Detector logic component for the TLC.
    class DetectorLogic < Component
      include Modules::CommandValidation

      attr_writer :value, :traffic_measurements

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

      def measurement_status?(code)
        Modules::TrafficData::DETECTOR_CODES.include?(code)
      end

      def measure_status(code, name, from:, to:)
        return [Clock.to_s(from), 'recent'] if name == 'starttime'

        value = @traffic_measurements&.call(code, name, from: from, to: to)
        value.nil? ? [nil, 'unknown'] : [value, 'recent']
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
