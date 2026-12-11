module RSMP
  class Supervisor < Node
    # Configuration options for supervisors.
    class Options < RSMP::Options
      def defaults
        {
          'ip' => '0.0.0.0',
          'port' => 12_111,
          'connection_role' => 'server',
          'ips' => 'all',
          'default' => {
            'sxls' => default_sxls,
            'intervals' => default_intervals,
            'timeouts' => default_timeouts.merge('command' => 10, 'status_response' => 10)
          }
        }
      end

      def schema_file
        'supervisor.json'
      end

      def self.settings_for_site(config, id)
        sites = config.fetch('sites', {})
        Config.merge(config.fetch('default', {}), sites.fetch(id) { sites['default'] })
      end

      private

      def apply_defaults(options)
        config = super
        return config if options.dig('default', 'sxls')

        base = config.fetch('default')
        base['sxls'] = default_sxls(base['core_version'])
        config.fetch('sites', {}).each_value do |site|
          next unless site.key?('core_version') && !site.key?('sxls')

          site['sxls'] = default_sxls(site['core_version'])
        end
        config
      end

      def validate_effective!(config)
        sites = config.fetch('sites', {}).keys.to_h { |id| [id, self.class.settings_for_site(config, id)] }
        effective = config.merge('sites' => sites)
        validate!(effective, path: File.join(SCHEMAS_PATH, 'required_supervisor_settings.json'))
      end
    end
  end
end
