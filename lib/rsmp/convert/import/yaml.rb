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
          sxl.merge!(types: document.data.fetch('types', {}), source: document.path) if meta.key?('sxl_scheme_version')
          add_messages(document, sxl)
          sxl
        end

        def self.add_messages(document, sxl)
          document.message_codes.each do |message|
            sxl.fetch(message.group)[message.id] = message.attributes.merge('component' => message.component)
          end
        end
      end
    end
  end
end
