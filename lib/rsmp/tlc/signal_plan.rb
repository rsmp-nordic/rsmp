module RSMP
  module TLC
    # A Traffic Light Controller Signal Plan.
    # A signal plan is a description of how all signal groups should change
    # state over time.
    class SignalPlan
      attr_reader :number, :states, :dynamic_bands, :cycle_time
      attr_accessor :offset

      def initialize(number:, cycle_time:, states:, dynamic_bands:)
        @number = number
        @offset = 0
        @states = states
        @dynamic_bands = (dynamic_bands || {}).each_with_object({}) do |(band, value), bands|
          id = Integer(band.to_s, 10, exception: false)
          raise ConfigurationError, "Invalid dynamic band #{band.inspect}" unless id
          raise ConfigurationError, "Duplicate dynamic band #{id} in plan #{number}" if bands.key?(id)

          bands[id] = value
        end
        self.cycle_time = cycle_time
      end

      def dynamic_bands_string
        str = @dynamic_bands.map { |band, value| "#{@number}-#{band}-#{value}" }.join(',')
        return nil if str == ''

        str
      end

      def cycle_millisecond(now)
        ((now.to_r - @offset) * 1000).floor % (@cycle_time * 1000)
      end

      def set_band(band, value)
        @dynamic_bands[band.to_i] = value.to_i
      end

      def get_band(band)
        @dynamic_bands[band.to_i]
      end

      def cycle_time=(cycle_time)
        unless cycle_time.is_a?(Integer) && cycle_time.positive?
          raise ArgumentError, 'Cycle time must be a positive whole number of seconds'
        end

        @cycle_time = cycle_time
      end
    end
  end
end
