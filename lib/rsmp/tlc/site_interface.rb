module RSMP
  # Traffic Light Controller SXL support.
  module TLC
    # Site-side TLC SXL interface.
    class SiteInterface < RSMP::SXL::SiteInterface
      COMPONENT_TYPES = { 'main' => 'Traffic Light Controller', 'signal_group' => 'Signal group',
                          'detector_logic' => 'Detector logic' }.freeze

      def sxl_component_type(component)
        COMPONENT_TYPES.fetch(component.component_type) { super }
      end
    end

    RSMP::SXL::Registry.register_interface SiteInterface
  end
end
