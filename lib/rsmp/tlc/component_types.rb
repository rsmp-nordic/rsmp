module RSMP
  # Traffic Light Controller SXL support.
  module TLC
    # Maps simulator group names to the component types declared in TLC SXL files.
    module ComponentTypes
      TYPES = { 'main' => 'Traffic Light Controller', 'signal_group' => 'Signal group',
                'detector_logic' => 'Detector logic' }.freeze

      def sxl_component_type(component)
        TYPES.fetch(component.component_type) { super }
      end
    end
  end
end
