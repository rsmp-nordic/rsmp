module RSMP
  module SXL
    # SXL interface used by a site-side proxy.
    class SiteInterface < Interface
      def alarm_definitions(component)
        catalogue = Schema.sxl_catalogue(name, Schema.sanitize_version(version), :alarms)
        type = sxl_component_type(component)
        return {} unless type

        catalogue.select { |_code, entry| entry['component'] == type }
      end

      def sxl_component_type(component)
        component.component_type
      end

      def process_message(message)
        proxy.process_sxl_request message
      end
    end
  end
end
