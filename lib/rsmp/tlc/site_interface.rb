module RSMP
  # Traffic Light Controller SXL support.
  module TLC
    # Site-side TLC SXL interface.
    class SiteInterface < RSMP::SXL::SiteInterface
      include ComponentTypes

      # Initial reports describe the simulator before it has observed a fault.
      def alarm_definitions(component)
        definitions = super
        return definitions unless Schema.sxl_metadata(name, sxl_version)['sxl_scheme_version'] == 2

        definitions.to_h do |code, definition|
          values = initial_alarm_values(component, code)
          returns = values.map { |key, value| { 'n' => key, 'v' => value } }
          [code, definition.merge('rvs' => returns)]
        end
      end

      private

      def initial_alarm_values(component, code)
        case code
        when 'A0007' then { 'protocol' => 'rsmp' }
        when 'A0008' then { 'timeplan' => (main.plan if main.respond_to?(:plan)) || 1 }
        when 'A0201', 'A0202' then { 'colors' => [] }
        when 'A0301', 'A0302', 'A0303', 'A0304'
          detector_alarm_values(component, code)
        else {}
        end
      end

      def detector_alarm_values(component, code)
        active = component.respond_to?(:value) && component.value
        values = { 'detector' => component.c_id, 'type' => 'loop', 'errormode' => active ? 'on' : 'off',
                   'manual' => component.respond_to?(:forced?) && component.forced? }
        values['logicerror'] = active ? 'always_on' : 'always_off' if %w[A0302 A0304].include?(code)
        values
      end
    end

    RSMP::SXL::Registry.register_interface SiteInterface
  end
end
