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
          raise ConfigurationError, "Invalid dynamic band #{band.inspect}" unless id&.between?(1, 10)
          raise ConfigurationError, "Duplicate dynamic band #{id} in plan #{number}" if bands.key?(id)
          unless value.is_a?(Integer) && value.between?(0, 99)
            raise ConfigurationError, "Invalid band extension #{value.inspect}"
          end

          bands[id] = value
        end.freeze
        self.cycle_time = cycle_time
      end

      def dynamic_bands_string
        str = @dynamic_bands.map { |band, value| "#{@number}-#{band}-#{value}" }.join(',')
        return nil if str == ''

        str
      end

      def traffic_parameters
        { 'cycle_time' => cycle_time, 'offset' => offset, 'states' => states, 'dynamic_bands' => dynamic_bands }
      end

      def cycle_millisecond(now)
        ((now.to_r - @offset) * 1000).floor % (@cycle_time * 1000)
      end

      def set_band(band, value)
        update_bands(["#{band}-#{value}"])
      end

      def update_bands(items)
        @dynamic_bands = @dynamic_bands.merge(band_changes(items)).freeze
      end

      def band_changes(items)
        raise InvalidMessage, 'Missing dynamic band settings' if items.empty?

        items.each_with_object({}) do |item, changes|
          match = /\A(\d{1,2})-(\d{1,2})\z/.match(item)
          raise InvalidMessage, "Invalid dynamic band setting #{item.inspect}" unless match

          band, seconds = match.captures.map(&:to_i)
          raise InvalidMessage, "Unknown dynamic band #{band} in plan #{@number}" unless @dynamic_bands.key?(band)
          raise InvalidMessage, "Duplicate dynamic band #{band}" if changes.key?(band)

          changes[band] = seconds
        end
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
