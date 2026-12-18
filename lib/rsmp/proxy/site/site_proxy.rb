module RSMP
  # Handles a supervisor-side proxy for a connected site.
  class SiteProxy < Proxy
    include Components
    include SiteComponentInventory
    include Modules::Status
    include Modules::AggregatedStatus
    include Modules::Alarms
    include Modules::Commands
    include SiteProxyConnection
    include SiteSxlSelection

    attr_reader :supervisor, :site_id, :site_ids

    def initialize(options)
      super(options.merge(node: options[:supervisor]))
      initialize_components
      @supervisor = options[:supervisor]
      @settings = @supervisor.supervisor_settings.clone
      @site_id = options[:site_id]
      @configured_site_settings = options[:site_settings]
      @status_subscriptions = {}
    end

    def clear
      super
      @site_ids = [].freeze
    end

    def revive(options)
      super
      @supervisor = options[:supervisor]
      @settings = @supervisor.supervisor_settings.clone
      @configured_site_settings = options[:site_settings]
    end

    def node
      supervisor
    end

    def handshake_complete
      super
      sxl_summary = accepted_sxls.map { |item| "#{item['name']} #{item['version']}" }.join(', ')
      log "Connection to site #{@site_id} established, using core #{@core_version}, SXLs [#{sxl_summary}]",
          level: :info
      start_watchdog
    end

    def process_message(message)
      return super if handled_by_parent?(message)

      case message
      when StatusUnsubscribe, AggregatedStatusRequest
        will_not_handle message
      when ComponentList
        process_component_list message
      when AggregatedStatus
        process_aggregated_status message
      when AlarmIssue, AlarmSuspended, AlarmResumed, AlarmAcknowledged,
           CommandResponse, StatusResponse, StatusUpdate
        handle_interface_message message
      else
        super
      end
    end

    def handled_by_parent?(message)
      message.is_a?(CommandRequest) || message.is_a?(StatusRequest) || message.is_a?(StatusSubscribe)
    end

    def handle_interface_message(message)
      interface = sxl_interface_for message
      interface.validate_message! message
      record_interface_message message
      interface.process_message message
    end

    def record_interface_message(message)
      case message
      when AlarmIssue, AlarmSuspended, AlarmResumed, AlarmAcknowledged
        process_alarm message
      when CommandResponse
        process_command_response message
      when StatusResponse
        process_status_response message
      when StatusUpdate
        process_status_update message
      end
    end

    def version_accepted(message)
      log "Received Version message for site #{@site_id}", message: message, level: :log
      start_timer
      acknowledge message
      response_id = core_3_3_0_or_newer? ? (@supervisor.site_id || @site_id) : @site_ids
      send_version_response response_id, core_versions
      @use_alarms = @site_settings['use_alarms'] != false if core_3_3_0_or_newer?
      @version_determined = true
    end

    def acknowledged_first_ingoing(message)
      case message.type
      when 'Watchdog'
        send_watchdog
      end
    end

    def acknowledged_first_outgoing(message)
      case message.type
      when 'Watchdog'
        if core_3_3_0_or_newer?
          @outgoing_watchdog_acknowledged = true

        else
          handshake_complete
        end
      end
    end

    def validate_ready(action)
      return Result.success(self) if ready?

      Result.failure(
        :not_ready,
        message: "Can't #{action} because connection is not ready. (Currently #{@state})",
        source: :connection,
        context: { action: action, state: @state, session_id: session_id }
      )
    end

    def validate_ready!(action)
      validate_ready(action).value!
    end

    def missing_component_result
      Result.failure(:missing_component, source: :local, message: 'Site has no main component. Supply a component ID.')
    end

    def version_acknowledged; end

    def site_ids_changed
      @supervisor.site_ids_changed
    end

    def state_changed
      super
      site_ids_changed
    end

    def watchdog_interval=(interval)
      @settings['intervals']['watchdog'] = interval
    end

    def process_version(message)
      return extraneous_version message if @version_determined

      check_core_version message
      validate_version! message, step: 'Request'
      check_site_ids message
      check_sxl_version message
      version_accepted message
    end

    def check_site_ids(message)
      ids = message.site_ids
      site_id = ids.first
      raise HandshakeError, 'Unexpected site identity' if core_3_3_0_or_newer? && @site_id && @site_id != site_id

      @supervisor.check_site_id site_id
      @site_ids = ids.map(&:-@).freeze
      @site_id ||= site_id
      site_ids_changed
    end

    def find_site_settings(site_id)
      @supervisor.site_id_to_site_setting(site_id)
    end

    def setup_site_settings
      @site_settings = @configured_site_settings || find_site_settings(@site_id)
      @sxls = configured_sxls
      @accepted_sxls = @sxls.dup
      build_sxl_interfaces
      setup_components @site_settings['components']
    end
  end
end
