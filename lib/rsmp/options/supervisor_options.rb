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
            'sxls' => {
              'tlc' => RSMP::Schema.latest_version(:tlc)
            },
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
        config.fetch('default', {}).deep_merge(sites.fetch(id) { sites['default'] })
      end

      private

      def validate_effective!(config)
        sites = config.fetch('sites', {}).keys.to_h { |id| [id, self.class.settings_for_site(config, id)] }
        effective = config.merge('sites' => sites)
        validate!(effective, path: File.join(SCHEMAS_PATH, 'required_supervisor_settings.json'))
      end
    end
  end
end
