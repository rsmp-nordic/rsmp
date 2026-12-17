require 'ipaddr'

module RSMP
  class Supervisor < Node
    module Modules
      # Handles supervisor configuration and site settings
      module Configuration
        def handle_supervisor_settings(supervisor_settings)
          supervisor_settings = denormalize_supervisor_sxls(supervisor_settings || {})
          options = RSMP::Supervisor::Options.new(supervisor_settings || {})
          @supervisor_settings = options.to_h
          @framing_options = @supervisor_settings.fetch('framing', {}).transform_keys(&:to_sym)
          ips = @supervisor_settings.fetch('ips')
          @allowed_ips = ips == 'all' ? nil : ips.map { |ip| IPAddr.new(ip).native }
          @core_version = @supervisor_settings.dig('default', 'core_version')
          check_site_sxls
        end

        def denormalize_supervisor_sxls(settings)
          settings = settings.merge('default' => denormalize_site_sxls(settings['default'])) if settings['default']
          return settings unless settings['sites']

          settings.merge(
            'sites' => settings['sites'].transform_values { |site_settings| denormalize_site_sxls(site_settings) }
          )
        end

        def denormalize_site_sxls(settings)
          sxls = settings['sxls']
          return settings unless sxls.is_a?(Array)

          settings.merge(
            'sxls' => sxls.to_h { |sxl| [sxl['name'], sxl['versions'] || sxl['version']] }
          )
        end

        def check_site_sxls
          check_site_versions('default', @supervisor_settings.fetch('default'))
          @supervisor_settings.fetch('sites', {}).each_key do |id|
            check_site_versions(id, site_id_to_site_setting(id))
          end
        end

        def check_site_versions(id, settings)
          check_configured_sxls(id, settings['sxls'])
          check_configured_core_version(id, settings['core_version'])
        rescue RSMP::Schema::UnknownSchemaError => e
          raise RSMP::ConfigurationError, "Configuration error for site '#{id}': #{e}"
        end

        def check_configured_sxls(site_id, sxls)
          raise RSMP::ConfigurationError, "Configuration error for site '#{site_id}': No SXLs specified" unless sxls

          sxls.each do |sxl|
            name = sxl['name']
            if name.to_s == 'core'
              raise RSMP::ConfigurationError,
                    "Configuration error for site '#{site_id}': SXL name cannot be core"
            end

            (sxl['versions'] || [sxl['version']]).each { |version| RSMP::Schema.find_schema! name, version }
          end
        end

        def check_configured_core_version(site_id, core_version)
          return unless core_version
          return if %w[all latest].include? core_version
          return if RSMP::Schema.normalize_core_version core_version

          raise RSMP::ConfigurationError,
                "Configuration error for site '#{site_id}': Unknown core version: #{core_version}"
        end

        def site_id_to_site_setting(site_id)
          Options.settings_for_site(@supervisor_settings, site_id)
        end

        def ip_to_site_settings(ip)
          site_id_to_site_setting(ip)
        end
      end
    end
  end
end
