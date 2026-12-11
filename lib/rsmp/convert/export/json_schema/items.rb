module RSMP
  module Convert
    module Export
      # Converts SXL definitions to JSON Schema files.
      module JSONSchema
        def self.argument_schema(argument)
          argument.is_a?(VersionTwo::Argument) ? argument.schema : build_value(argument)
        end

        # convert yaml alarm/status/command item to corresponding json schema
        def self.build_item(item, property_key: 'v', guard: nil)
          schema = {
            '$schema' => 'https://json-schema.org/draft/2020-12/schema',
            'description' => item['description']
          }
          arguments = item['arguments']
          if arguments.nil? || arguments.empty?
            schema['properties'] = { 'n' => false } if item.key?(:required)
            return schema
          end

          schema['properties'] = { 'n' => { 'enum' => arguments.keys.sort } }
          rules = arguments.map do |name, argument|
            {
              'if' => { 'properties' => { 'n' => { 'const' => name } } },
              'then' => { 'properties' => { property_key => argument_schema(argument) } }
            }
          end
          return schema.merge('allOf' => rules) unless guard

          schema.merge(
            'if' => { '$ref' => "../defs/guards.json#/$defs/#{guard}" },
            'then' => {},
            'else' => { 'allOf' => rules }
          )
        end
      end
    end
  end
end
