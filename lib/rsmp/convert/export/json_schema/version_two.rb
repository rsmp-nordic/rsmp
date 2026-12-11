require 'json_schemer'
require_relative 'value_schema'

module RSMP
  module Convert
    module Export
      module JSONSchema
        # Adapts the v2 argument map to RSMP's arrays of name/value entries.
        class VersionTwo
          Argument = Data.define(:schema, :descriptor)
          GROUPS = %i[alarms statuses commands].freeze

          def initialize(sxl)
            @sxl = sxl
            @source = sxl.fetch(:source, 'SXL')
            version = sxl[:meta]['sxl_scheme_version']
            unless 2.eql?(version)
              raise ArgumentError,
                    "#{@source}: unsupported meta.sxl_scheme_version #{version.inspect}"
            end

            @types = sxl.fetch(:types, {})
            raise ArgumentError, "#{@source}: types must be a mapping" unless @types.is_a?(Hash)

            @compiler = ValueSchema.new(@types)
          end

          def compile(out)
            definitions = @types.to_h do |name, schema|
              path = "#{@source}: types/#{name}"
              @compiler.check_name(name, path)
              [name, @compiler.resource(schema, path, "type-#{Digest::SHA256.hexdigest(name)}")]
            end
            unless definitions.empty?
              out['defs/types.json'] = JSONSchema.output_json('$schema' => ValueSchema::DRAFT, '$defs' => definitions)
            end
            compiled = @sxl.dup
            GROUPS.each do |group|
              compiled[group] = @sxl.fetch(group).to_h { |code, item| [code, compile_message(group, code, item)] }
            end
            compiled
          end

          private

          def compile_message(group, code, item)
            path = "#{@source}: #{item['component']}/#{group}/#{code}"
            raise ArgumentError, "#{path}/required: use optional to list optional arguments" if item.key?('required')
            return item unless item.key?('arguments') || item.key?('optional')

            fields = item.fetch('arguments', {})
            raise ArgumentError, "#{path}/arguments: expected a mapping of names to schemas" unless fields.is_a?(Hash)

            arguments = compile_arguments(fields, group, code, "#{path}/arguments")
            required = required_names(fields, item.fetch('optional', []), path)
            item.merge('arguments' => arguments, :required => required)
          end

          def compile_arguments(fields, group, code, path)
            fields.to_h do |name, schema|
              raise ArgumentError, "#{path}: expected a string name" unless name.is_a?(String)

              id = Digest::SHA256.hexdigest(JSON.generate([group, code, name]))
              value = @compiler.resource(schema, "#{path}/#{name}", "value-#{id}")
              [name, Argument.new(value, @compiler.descriptor(schema))]
            end
          end

          def required_names(fields, optional, path)
            unless optional.is_a?(Array) && optional.uniq == optional && optional.all? { |name| fields.key?(name) }
              raise ArgumentError, "#{path}/optional: expected a list of distinct declared argument names"
            end

            (fields.keys - optional).sort
          end
        end
      end
    end
  end
end
