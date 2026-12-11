require 'uri'
require_relative 'string_list_enum'
require_relative 'string_list_pattern'

module RSMP
  module Convert
    module Export
      module JSONSchema
        # Translate type names only in schema positions. Instance data (enum, const,
        # default and examples) may itself contain keys named "type" or "items".
        class ValueSchema
          DRAFT = 'https://json-schema.org/draft/2020-12/schema'.freeze
          TYPES = %w[array boolean integer null number object string].freeze
          CORE = %w[base64 timestamp boolean_as_string integer_as_string number_as_string
                    boolean_list_as_string integer_list_as_string number_list_as_string string_list_as_string].freeze
          NUMERIC_LISTS = %w[integer_list_as_string number_list_as_string].freeze
          BOUNDS = %w[minimum maximum].freeze
          ITEM_KEYWORDS = { 'integer_list_as_string' => (BOUNDS + ['enum']).freeze, 'number_list_as_string' => BOUNDS,
                            'string_list_as_string' => %w[enum pattern].freeze }.freeze
          LIST_ITEMS = 'list_as_string_items'.freeze
          MAPS = %w[$defs definitions properties patternProperties dependentSchemas].freeze
          LISTS = %w[allOf anyOf oneOf prefixItems].freeze
          SINGLES = %w[not if then else items contains additionalProperties propertyNames
                       unevaluatedItems unevaluatedProperties contentSchema].freeze
          LEGACY = %w[values min max range optional].freeze

          def initialize(types)
            @types = types
          end

          def check_name(name, path)
            return if name.is_a?(String) && !name.empty? && !(TYPES + CORE).include?(name)

            raise ArgumentError, "#{path}: expected a distinct SXL type name"
          end

          def resource(schema, path, id)
            result = compile(schema, path)
            if (error = JSONSchemer.draft202012.validate(result).first)
              raise ArgumentError, "#{path}#{error['data_pointer']}: #{error['error']}"
            end

            # Give local fragment references their own resource when embedded in a message or $defs.
            result = { '$id' => id }.merge(result) if result.is_a?(Hash) && local_scope?(schema)
            result
          end

          # A recursive name points to an ancestor in this argument's finite index descriptor.
          def descriptor(schema, seen = {}, path = [])
            return {} unless schema.is_a?(Hash)

            type = schema['type']
            if @types.key?(type)
              return { 'ancestor' => seen[type] } if seen.key?(type)

              return descriptor(@types.fetch(type), seen.merge(type => path), path)
            end
            case type
            when 'array' then array_descriptor(schema, seen, path)
            when 'object' then object_descriptor(schema, seen, path)
            when String then type
            else {}
            end
          end

          private

          def object_descriptor(schema, seen, path)
            fields = schema.fetch('properties', {}).to_h do |name, sub|
              [name, descriptor(sub, seen, path + ['properties', name])]
            end
            { 'type' => 'object', 'properties' => fields }
          end

          def array_descriptor(schema, seen, path)
            array = { 'type' => 'array' }
            array['elements'] = descriptor(schema['items'], seen, path + ['elements']) if schema.key?('items')
            if schema['prefixItems']
              array['prefixItems'] = schema['prefixItems'].map.with_index do |sub, index|
                descriptor(sub, seen, path + ['prefixItems', index])
              end
            end
            array
          end

          def local_scope?(schema)
            case schema
            when Hash
              schema.key?('$anchor') || schema.key?('$dynamicAnchor') ||
                %w[$ref $dynamicRef].any? { |key| schema[key].to_s.start_with?('#') } ||
                schema.each_value.any? { |value| local_scope?(value) }
            when Array then schema.any? { |value| local_scope?(value) }
            else false
            end
          end

          def compile(schema, path)
            return schema if [true, false].include?(schema)
            raise ArgumentError, "#{path}: expected a schema object or boolean" unless schema.is_a?(Hash)

            if (key = (schema.keys & LEGACY).first)
              raise ArgumentError, "#{path}/#{key}: legacy keyword in a version 2 schema"
            end

            result = schema.except('type', LIST_ITEMS).to_h do |key, value|
              [key, compile_keyword(key, value, "#{path}/#{key}")]
            end
            apply_type(result, schema['type'], path) if schema.key?('type')
            apply_list_items(result, schema, path) if schema.key?(LIST_ITEMS)
            result
          end

          def compile_keyword(key, value, path)
            case key
            when *MAPS
              compile_mapping(value, path)
            when *LISTS
              raise ArgumentError, "#{path}: expected a sequence" unless value.is_a?(Array)

              value.map.with_index { |sub, index| compile(sub, "#{path}/#{index}") }
            when *SINGLES
              if key == 'items' && legacy_items?(value)
                raise ArgumentError, "#{path}: use type: object and properties for named fields"
              end

              compile(value, path)
            else value
            end
          end

          def compile_mapping(value, path)
            raise ArgumentError, "#{path}: expected a mapping" unless value.is_a?(Hash)

            value.to_h do |name, sub|
              raise ArgumentError, "#{path}: expected a string key" unless name.is_a?(String)

              [name, compile(sub, "#{path}/#{name}")]
            end
          end

          def legacy_items?(value)
            return false unless value.is_a?(Hash) && !value.empty? && value.values.all?(Hash)

            !value.keys.intersect?(MAPS + SINGLES + %w[const default])
          end

          def apply_type(result, type, path)
            if type.is_a?(Array)
              return result['type'] = type if (type - TYPES).empty?
              raise ArgumentError, "#{path}/type: repeated type" unless type.uniq == type

              bounds = result.slice(*BOUNDS)
              branches = type.map { |name| compile(bounds.merge('type' => name), path) }
              (result['allOf'] ||= []) << { 'anyOf' => branches }
            elsif TYPES.include?(type)
              result['type'] = type
            else
              apply_alias(result, type, path)
            end
          end

          def apply_alias(result, type, path)
            intersect(result, alias_schema(type, path))
            encoded = wire_type(type, path)
            bounds = result.slice(*BOUNDS)
            return if bounds.empty?

            if NUMERIC_LISTS.include?(encoded)
              raise ArgumentError, "#{path}/#{bounds.keys.first}: put numeric list bounds under #{LIST_ITEMS}"
            elsif %w[integer_as_string number_as_string].include?(encoded)
              BOUNDS.each { |key| result.delete(key) }
              apply_string_bounds(result, encoded, bounds, path)
            end
          end

          def alias_schema(type, path)
            if @types.key?(type)
              token = URI.encode_uri_component(type.gsub('~', '~0').gsub('/', '~1'))
              { '$ref' => "../defs/types.json#/$defs/#{token}" }
            elsif CORE.include?(type)
              JSONSchema.build_value('type' => type)
            else
              raise ArgumentError, "#{path}/type: unknown type #{type.inspect}"
            end
          end

          def apply_list_items(result, schema, path)
            path = "#{path}/#{LIST_ITEMS}"
            encoded = wire_type(schema['type'], path)
            items = schema.fetch(LIST_ITEMS)
            check_item_keywords(items, encoded, path)

            if items.key?('pattern')
              pattern = StringListPattern.compile(items['pattern'], "#{path}/pattern")
              intersect(result, { 'pattern' => pattern })
            end
            if items.key?('enum')
              pattern = StringListEnum.pattern(items['enum'], "#{path}/enum",
                                               integers: encoded == 'integer_list_as_string')
              intersect(result, { 'pattern' => pattern })
            end
            bounds = items.slice(*BOUNDS)
            apply_string_bounds(result, encoded, bounds, path) unless bounds.empty?
          end

          def check_item_keywords(items, encoded, path)
            raise ArgumentError, "#{path}: expected a mapping" unless items.is_a?(Hash)

            allowed = ITEM_KEYWORDS[encoded]
            raise ArgumentError, "#{path}: requires an encoded numeric or string list" unless allowed

            unsupported = items.keys - allowed
            return if unsupported.empty?

            raise ArgumentError, "#{path}/#{unsupported.first}: supported keywords are #{allowed.join(', ')}"
          end

          def apply_string_bounds(result, encoded, bounds, path)
            bounds.each do |key, value|
              next if value.is_a?(Numeric) && value.finite?

              raise ArgumentError, "#{path}/#{key}: expected a finite number"
            end
            pattern = NumericStringBounds.excluded_pattern(
              *bounds.values_at(*BOUNDS), list: NUMERIC_LISTS.include?(encoded), decimal: encoded.start_with?('number')
            )
            intersect(result, { 'not' => { 'type' => 'string', 'pattern' => pattern } })
          end

          def wire_type(type, path)
            seen = []
            while @types.key?(type)
              raise ArgumentError, "#{path}/type: cyclic alias #{type.inspect}" if seen.include?(type)

              seen << type
              definition = @types[type]
              type = definition.is_a?(Hash) && definition['type']
            end
            type
          end

          def intersect(result, constraint)
            if result.keys.intersect?(constraint.keys)
              (result['allOf'] ||= []) << constraint
            else
              result.merge!(constraint)
            end
          end
        end
      end
    end
  end
end
