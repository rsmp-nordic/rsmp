require_relative 'numeric_string_bounds'

module RSMP
  module Convert
    module Export
      # Converts SXL definitions to JSON Schema files.
      module JSONSchema
        DIRECT_JSON_TYPES = {
          'boolean' => 'boolean',
          'integer' => 'integer',
          'number' => 'number',
          'object' => 'object',
          'null' => 'null'
        }.freeze

        DEFINITION_REFS = {
          'boolean_as_string' => '../defs/definitions.json#/boolean',
          'timestamp' => '../defs/definitions.json#/timestamp',
          'integer_as_string' => '../defs/definitions.json#/integer',
          'long_as_string' => '../defs/definitions.json#/integer'
        }.freeze

        # convert a yaml item to json schema
        def self.build_value(item)
          out = {}
          out['description'] = item['description'] if item['description']
          if item['type'] =~ /_list(_as_string)?$/
            handle_string_list item, out
          else
            handle_types item, out
            handle_enum item, out
            handle_pattern item, out
          end
          apply_numeric_bounds(item, out)
          out
        end

        # convert an item which is not a string-list, to json schema
        def self.handle_types(item, out)
          type = item['type']
          return build_json_array_type(item, out) if type == 'array'
          return build_number_as_string_type(out) if type == 'number_as_string'
          return build_base64_type(out) if type == 'base64'
          return out['$ref'] = DEFINITION_REFS[type] if DEFINITION_REFS.key?(type)

          out['type'] = DIRECT_JSON_TYPES.fetch(type, 'string')
        end

        def self.build_base64_type(out)
          out.merge!('type' => 'string', 'contentEncoding' => 'base64',
                     'not' => { 'type' => 'string', 'pattern' => '[^A-Za-z0-9+/=]' },
                     'pattern' => '^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$')
        end

        def self.apply_numeric_bounds(item, out)
          minimum, maximum = numeric_bounds(item)
          return unless minimum || maximum

          type = item['type']
          case type
          when 'integer', 'number'
            out.merge!({ 'minimum' => minimum, 'maximum' => maximum }.compact)
          when 'integer_as_string', 'long_as_string', 'number_as_string',
               'integer_list', 'integer_list_as_string', 'number_list', 'number_list_as_string'
            pattern = NumericStringBounds.excluded_pattern(minimum, maximum, list: type.include?('list'),
                                                                             decimal: type.start_with?('number'))
            out['not'] = { 'type' => 'string', 'pattern' => pattern }
          end
        end

        def self.numeric_bounds(item)
          return item.values_at('min', 'max') if item.key?('min') || item.key?('max')

          return unless item['range'].is_a?(String)

          /\A\[(-?\d+)-(-?\d+)\]\z/.match(item['range'])&.captures&.map(&:to_i)
        end

        def self.build_json_array_type(item, out)
          if item['items']
            build_json_array item['items'], out
          else
            out['type'] = 'array'
          end
        end

        def self.build_number_as_string_type(out)
          out['type'] = 'string'
          out['pattern'] = '^-?(?:0|[1-9][0-9]*)(?:\\.[0-9]+)?$'
        end

        # convert an yaml item with type: array to json schema
        def self.build_json_array(item, out)
          required = item.reject { |_k, v| v['optional'] == true }.keys.sort
          out.merge!({
                       'type' => 'array',
                       'items' => {
                         'type' => 'object',
                         'required' => required,
                         'unevaluatedProperties' => false
                       }
                     })
          out['items']['properties'] = {}
          item.each_pair do |key, v|
            out['items']['properties'][key] = build_value(v)
          end
          out
        end

        # convert a yaml item with list: true to json schema
        def self.handle_string_list(item, out)
          case item['type']
          when 'boolean_list', 'boolean_list_as_string'
            out['$ref'] = '../defs/definitions.json#/boolean_list'
          when 'integer_list', 'integer_list_as_string'
            out['$ref'] = '../defs/definitions.json#/integer_list'
          when 'number_list', 'number_list_as_string'
            out['$ref'] = '../defs/definitions.json#/number_list'
          when 'string_list', 'string_list_as_string'
            out['$ref'] = '../defs/definitions.json#/string_list'
          else
            raise "Error: List of #{item['type']} is not supported: #{item.inspect}"
          end

          if item['values']
            value_list = item['values'].keys.join('|')
            out['pattern'] = /(?-mix:^(#{value_list})(?:,(#{value_list}))*$)/
          end

          handle_pattern item, out
        end

        # convert yaml values to json schema enum
        def self.handle_enum(item, out)
          return unless item['values']

          values = enum_keys(item)
          values = stringify_values(values) if string_type? item
          out['enum'] = values
        end

        def self.string_type?(item)
          type = item['type'].to_s
          type == 'string' || type.end_with?('_as_string') || %w[base64 timestamp].include?(type)
        end

        def self.enum_keys(item)
          case item['values']
          when Hash
            validate_hash_values! item
            item['values'].keys.sort
          when Array
            item['values'].sort
          else
            raise 'Error: Values must be specified as either a Hash or an Array, ' \
                  "got #{item['values'].class}"
          end
        end

        def self.validate_hash_values!(item)
          item['values'].each_pair do |k, v|
            next unless ['', nil].include?(v)

            raise "Error: '#{k}' has empty value in #{item}. " \
                  '(When using a hash to specify \'values\', the hash values cannot be empty.)'
          end
        end

        def self.stringify_values(values)
          values.map { |v| v.is_a?(Integer) || v.is_a?(Float) ? v.to_s : v }
        end

        # convert yaml pattern to json schema
        def self.handle_pattern(item, out)
          return unless item['pattern']

          out['allOf'] = [{ 'pattern' => out.delete('pattern') }] if out['pattern']
          out['pattern'] = item['pattern']
        end
      end
    end
  end
end
