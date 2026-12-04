module RSMP
  # Traffic Light Controller SXL support.
  module TLC
    # Site-side TLC SXL interface.
    class SiteInterface < RSMP::SXL::SiteInterface
      include ComponentTypes

      def validate_message!(message)
        super
        return unless message.is_a?(StatusRequest) || message.is_a?(StatusSubscribe)

        message.attributes.fetch('sS').each do |item|
          next unless /\AS020[1-8]\z/.match?(item['sCI'])
          next if message.is_a?(StatusSubscribe) && item['uRt'].to_f.positive? && !item['sOc']

          raise MessageRejected, "#{item['sCI']} requires an interval subscription with sendOnChange disabled"
        end
      end
    end

    RSMP::SXL::Registry.register_interface SiteInterface
  end
end
