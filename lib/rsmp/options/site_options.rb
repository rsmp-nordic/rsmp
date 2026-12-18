module RSMP
  class Site < Node
    # Configuration options for sites.
    class Options < RSMP::Options
      def defaults
        {
          'site_id' => 'RN+SI0001',
          'connection_role' => 'client',
          'ip' => '0.0.0.0',
          'supervisors' => default_supervisors,
          'sxls' => default_sxls,
          'intervals' => default_intervals,
          'timeouts' => default_timeouts,
          'send_after_connect' => true,
          'message_buffer' => default_message_buffer,
          'components' => default_components
        }
      end

      def schema_file
        'site.json'
      end

      private

      def validate_effective!(config)
        validate!(config, path: File.join(SCHEMAS_PATH, 'required_settings.json'))
        return if config.fetch('components').values.compact.any?(&:any?)

        raise ConfigurationError, "Configure at least one site component#{source_suffix}"
      end

      def default_message_buffer
        {
          'persistent' => false,
          'max_messages' => 10_000,
          'statuses' => true
        }
      end

      def default_supervisors
        [{ 'ip' => '127.0.0.1', 'port' => 12_111 }]
      end

      def default_intervals
        super.merge('timer' => 0.1)
      end

      def default_components
        { 'main' => { 'C1' => {} } }
      end

      def apply_defaults(options)
        defaults = defaults()
        defaults['sxls'] = default_sxls(options['core_version']) unless options.key?('sxls')
        defaults['components'] = {} if %w[3.3.0 latest].include?(options['core_version'])
        defaults['components']['main'] = options['components']['main'] if options.dig('components', 'main')
        data = Config.merge(defaults, options)
        port = data.dig('supervisors', 0, 'port')
        data['port'] ||= port if port
        data
      end
    end
  end
end
