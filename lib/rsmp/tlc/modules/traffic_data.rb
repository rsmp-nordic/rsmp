module RSMP
  module TLC
    module Modules
      # Aggregate traffic measurements use detector order from the controller configuration.
      module TrafficData
        DETECTOR_CODES = %w[S0201 S0202 S0203 S0204].freeze
        AGGREGATE_CODES = %w[S0205 S0206 S0207 S0208].freeze

        def measurement_status?(code)
          AGGREGATE_CODES.include?(code)
        end

        def measure_status(code, name, from:, to:)
          return [Clock.to_s(from), 'recent'] if name == 'start'
          return [nil, 'unknown'] if @detector_logics.empty?

          detector_code = DETECTOR_CODES.fetch(AGGREGATE_CODES.index(code))
          values = @detector_logics.map do |detector|
            value, quality = detector.measure_status(detector_code, name, from: from, to: to)
            quality == 'recent' ? value : -1
          end
          [values.join(','), 'recent']
        end
      end
    end
  end
end
