require 'bigdecimal'

module RSMP
  module Convert
    module Export
      module JSONSchema
        # JSON Schema numeric bounds apply to JSON numbers. Match out-of-range
        # values separately when the SXL encodes a number or list as a string.
        module NumericStringBounds
          module_function

          def excluded_pattern(minimum, maximum, list:, decimal:)
            alternatives = []
            alternatives << outside(decimal ? minimum : minimum.ceil, above: false, decimal: decimal) if minimum
            alternatives << outside(decimal ? maximum : maximum.floor, above: true, decimal: decimal) if maximum
            item = "(?:#{alternatives.join('|')})"
            list ? "(?:^|,)#{item}(?:,|$)" : "^#{item}$"
          end

          def outside(limit, above:, decimal:)
            negative = limit.negative? || (limit.zero? && !above)
            larger = negative ? !above : above
            magnitude = magnitude_pattern(limit.abs, larger: larger, decimal: decimal)
            pattern = "#{'-' if negative}0*(?:#{magnitude})"
            return pattern if larger

            other_sign = negative ? '[0-9]+' : '-[0-9]+'
            other_sign += '(?:\\.[0-9]+)?' if decimal
            "(?:#{pattern}|#{other_sign})"
          end

          def magnitude_pattern(limit, larger:, decimal:)
            whole, fraction = BigDecimal(limit.to_s).to_s('F').split('.')
            patterns = whole_patterns(whole, larger: larger)
            return patterns.join('|') unless decimal

            patterns.map! { |pattern| "#{pattern}(?:\\.[0-9]+)?" }
            fraction = fraction.sub(/0+\z/, '')
            patterns << whole if !larger && !fraction.empty?
            decimals = fraction_patterns(fraction, larger: larger)
            patterns << "#{whole}\\.(?:#{decimals.join('|')})" unless decimals.empty?
            patterns.join('|')
          end

          def whole_patterns(digits, larger:)
            patterns = differing_digits(digits, larger: larger) do |remaining|
              "[0-9]{#{remaining}}" if remaining.positive?
            end
            length = digits.length
            patterns << "[1-9][0-9]{#{length},}" if larger
            patterns << "[0-9]{1,#{length - 1}}" if !larger && length > 1
            patterns
          end

          def fraction_patterns(digits, larger:)
            patterns = differing_digits(digits, larger: larger) { '[0-9]*' }
            if larger
              patterns << "#{digits}0*[1-9][0-9]*"
            else
              (1...digits.size).each { |length| patterns << digits[0, length] }
            end
            patterns
          end

          # Equal-length digit strings are ordered by their first differing digit.
          def differing_digits(digits, larger:)
            digits.each_char.with_index.filter_map do |digit, index|
              first, last = larger ? [digit.to_i + 1, 9] : [0, digit.to_i - 1]
              next if first > last

              different = first == last ? first.to_s : "[#{first}-#{last}]"
              "#{digits[0...index]}#{different}#{yield(digits.length - index - 1)}"
            end
          end
        end
      end
    end
  end
end
