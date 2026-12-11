module RSMP
  class CLI < Thor
    # Private helpers for loading CLI configuration files.
    module Configuration
      private

      def load_site_configuration
        load_configuration(site_options_class, overrides: { 'core_version' => options[:core] }.compact)
      end

      def load_supervisor_configuration
        load_configuration(RSMP::Supervisor::Options)
      end

      def load_configuration(options_class, overrides: {})
        log_settings = { 'active' => true }
        return [overrides, log_settings] unless options[:config]

        options_object = options_class.load_file(options[:config], overrides: overrides)
        settings = options_object.to_h
        log_settings = Config.merge(log_settings, options_object.log_settings)
        [settings, log_settings]
      end
    end
  end
end
