module RSMP
  class SupervisorProxy < Proxy
    module Modules
      # Optional testing convention, not RSMP Core SXL negotiation.
      module SxlHints
        def start_handshake
          @sxls = configured_sxls
          @accepted_sxls = @sxls.dup
          @rejected_sxls = []
          send_version_request @site_settings['site_id'], advertised_core_versions
        end

        def configured_sxls
          selections = @site.hinted_sxl_versions(@ip, @port, peer_key: @peer_key)
          core = RSMP::Schema.normalize_core_version(@site_settings['core_version'])
          super.map do |item|
            next item unless item['versions']

            versions = core ? compatible_sxl_versions(item, core) : item['versions']
            hint = selections&.fetch(item['name'], nil)
            selected = versions.include?(hint) ? hint : versions.first
            selected ? item.merge('version' => selected) : item
          end
        end

        def process_not_ack(message)
          original = find_original_for_message(message)
          initial = original.is_a?(Version) && original.m_id == @initial_version_request&.m_id && !@version_determined
          super
          return unless initial

          legacy = original.versions.all? { |version| version_meets_requirement?(version, '<3.3.0') }
          apply_sxl_hint(message.attributes['rea'], original.versions) if legacy
          close(reason: :version_rejected)
        end

        def apply_sxl_hint(reason, offered = core_versions)
          selections = @site.hinted_sxl_versions(@ip, @port, peer_key: @peer_key)
          return unless selections

          version = parse_sxl_hint(reason)
          return unless version

          configured = primary_configured_sxl
          return unless configured && configured['versions']&.include?(version)
          return if configured['version'] == version
          return unless offered.any? { |core| RSMP::Schema.sxl_supports_core?(configured['name'], version, core) }

          name = configured['name']
          selections[name] = version
          # Subscriptions and queued messages belong to the previous SXL version.
          @status_subscriptions.clear
          @message_buffer.clear
          log "Following testing SXL hint: #{name} #{version} on next connection", level: :info
        end

        def parse_sxl_hint(reason)
          return unless reason.is_a?(String)

          hints = reason.scan(/\bhint:\s*([^\s;]+)/).flatten
          return unless hints.size == 1

          version = hints.first
          version if RSMP::Schema.strict_version?(version)
        end
      end
    end
  end
end
