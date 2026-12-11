module RSMP
  module Convert
    module Export
      module JSONSchema
        # Match enum members by their exact spelling in a comma-separated wire string.
        module StringListEnum
          def self.pattern(values, path, integers:)
            raise ArgumentError, "#{path}: expected a non-empty sequence" unless values.is_a?(Array) && !values.empty?

            alternatives = values.map.with_index do |value, index|
              if integers
                raise ArgumentError, "#{path}/#{index}: expected an integer" unless value.is_a?(Integer)

                next value.to_s
              end

              unless value.is_a?(String) && !value.include?(',')
                raise ArgumentError, "#{path}/#{index}: expected a string without commas"
              end

              # Escape only ECMAScript regex syntax. Spaces and hyphens are literals outside character classes.
              value.gsub(/[.*+?^${}()|\[\]\\]/) { |char| "\\#{char}" }
            end
            item = "(?:#{alternatives.join('|')})"
            "^#{item}(?:,#{item})*$"
          end
        end
      end
    end
  end
end
