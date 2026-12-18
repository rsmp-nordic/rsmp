module RSMP
  module SXL
    # SXL interface used by a site-side proxy.
    class SiteInterface < Interface
      def sxl_component_type(component)
        component.component_type
      end

      def validate_message!(message)
        component = components[message.attributes['cId']]
        return unless component && (type = sxl_component_type(component))

        attributes = message.attributes
        kind = Schema.message_code_kind(attributes)
        catalogue = Schema.sxl_catalogue(name, Schema.sanitize_version(sxl_version), kind)
        Schema.message_codes(attributes).each do |code|
          owner = catalogue.dig(code, 'component')
          next if !owner || owner == type

          raise MessageRejected, "#{code} requires #{owner}. Component #{component.c_id} has type #{type}"
        end
      end

      def alarm_definitions(component)
        catalogue = Schema.sxl_catalogue(name, Schema.sanitize_version(version), :alarms)
        type = sxl_component_type(component)
        return {} unless type

        catalogue.select { |_code, entry| entry['component'] == type }
      end

      def process_message(message)
        proxy.process_sxl_request message
      end
    end
  end
end
