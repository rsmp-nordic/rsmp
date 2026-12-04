require_relative '../../sxl/processing'

module RSMP
  module Convert
    module Import
      # Converts validated SXL definitions to the schema generator's catalogue.
      module YAML
        def self.read(path)
          catalogue(SXL::Processing::Document.load(path))
        end

        def self.parse(source)
          catalogue(SXL::Processing::Document.parse(source))
        end

        def self.convert(yaml)
          catalogue(SXL::Processing::Document.new(path: '(SXL source)', data: yaml))
        end

        def self.catalogue(document)
          meta = document.data.fetch('meta').dup
          meta['prefix'] = document.prefix if document.prefix
          sxl = { meta: meta, alarms: {}, statuses: {}, commands: {} }
          document.message_codes.each do |message|
            sxl.fetch(message.group)[message.id] = catalogue_item(message, meta)
          end
          sxl
        end

        def self.catalogue_item(message, meta)
          item = message.attributes.merge('component' => message.component)
          return item unless message.id == 'M0008' && meta.values_at('name', 'version') == %w[tlc 1.3.0]

          optional_detector_duration(item)
        end

        # TLC 1.3.0 defines omission of duration as an indefinite force.
        def self.optional_detector_duration(item)
          duration = item.dig('arguments', 'duration')
          return item unless duration

          item.merge('arguments' => item.fetch('arguments').merge('duration' => duration.merge('optional' => true)))
        end
      end
    end
  end
end
