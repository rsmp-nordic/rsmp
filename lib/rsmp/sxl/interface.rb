require 'forwardable'

module RSMP
  module SXL
    # Base interface for SXL-specific behavior on a proxy connection.
    class Interface
      extend Forwardable

      def_delegators :proxy,
                     :send_message,
                     :send_message!,
                     :send_message_and_collect,
                     :send_message_and_collect!,
                     :validate_ready,
                     :validate_ready!,
                     :use_soc?,
                     :log

      attr_reader :proxy, :name, :version

      def initialize(proxy:, name:, version:)
        @proxy = proxy
        @name = name
        @version = version
      end

      def node
        proxy.node
      end

      def components
        proxy.respond_to?(:components) ? proxy.components : proxy.site.components
      end

      def main
        proxy.respond_to?(:main) ? proxy.main : proxy.site.main
      end

      def sxl_version
        version
      end

      def core_version
        proxy.core_version
      end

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
    end
  end
end
