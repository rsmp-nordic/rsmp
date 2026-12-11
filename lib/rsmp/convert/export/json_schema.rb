# Export SXL to JSON Schema format

require 'yaml'
require 'json'
require 'fileutils'

require_relative 'json_schema/values'
require_relative 'json_schema/items'
require_relative 'json_schema/outputs'
require_relative 'json_schema/index'
require_relative 'json_schema/version_two'

module RSMP
  module Convert
    # Handles exporting SXL definitions.
    module Export
      # Converts SXL definitions to JSON Schema files.
      module JSONSchema
        BUNDLED_CORE_ROOT = File.expand_path('../../../../schemas/core', __dir__).freeze
        JSON_OPTIONS = {
          array_nl: "\n",
          object_nl: "\n",
          indent: '  ',
          space_before: ' ',
          space: ' ',
          ascii_only: true
        }.freeze

        def self.output_json(item)
          JSON.generate(item, JSON_OPTIONS)
        end

        def self.minimum_core_version(sxl)
          sxl.dig(:meta, 'minimum_core_version') || RSMP::Schema.latest_core_version
        end

        # Path to definitions.json for the fallback bundled core schema version
        def self.definitions_source(sxl, core_root = BUNDLED_CORE_ROOT)
          version = minimum_core_version(sxl)
          path = File.join(core_root, version, 'definitions.json')
          raise "Missing core definitions for RSMP #{version}" unless File.exist?(path)

          path
        end

        # generate the json schema from a string containing yaml
        def self.generate(sxl)
          out = {}
          if sxl[:meta].key?('sxl_scheme_version')
            sxl = VersionTwo.new(sxl).compile(out)
          elsif legacy_types?(sxl)
            sxl = normalize_legacy_types(sxl)
          end
          output_root out, sxl[:meta]
          output_alarms out, sxl[:alarms]
          output_statuses out, sxl[:statuses]
          output_commands out, sxl[:commands]
          output_sxl_index out, sxl
          out
        end

        def self.normalize_legacy_types(value)
          case value
          when Hash
            value.each_with_object({}) do |(key, child), memo|
              memo[key] = key == 'type' ? legacy_type(child) : normalize_legacy_types(child)
            end
          when Array
            value.map { |child| normalize_legacy_types(child) }
          else
            value
          end
        end

        def self.legacy_type(type)
          case type
          when 'boolean'
            'boolean_as_string'
          when 'integer'
            'integer_as_string'
          when 'long'
            'long_as_string'
          when 'number'
            'number_as_string'
          else
            type
          end
        end

        # convert yaml to json schema and write files to a folder
        def self.write(sxl, folder, core_root: BUNDLED_CORE_ROOT)
          out = generate sxl
          out.each_pair do |relative_path, str|
            path = File.join(folder, relative_path)
            FileUtils.mkdir_p File.dirname(path)
            File.open(path, 'w+') { |file| file.puts str }
          end
          # Copy definitions.json so each version folder is self-contained
          defs_dest = File.join(folder, 'defs', 'definitions.json')
          FileUtils.mkdir_p File.dirname(defs_dest)
          source = definitions_source(sxl, core_root)
          FileUtils.cp source, defs_dest
        end
      end
    end
  end
end
