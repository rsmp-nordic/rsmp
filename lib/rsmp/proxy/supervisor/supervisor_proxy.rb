require 'digest'
require_relative 'modules/sxl_hints'

module RSMP
  # Proxy used by sites to connect to a remote supervisor.
  class SupervisorProxy < Proxy
    include Proxy::Modules::PeerConnection
    include Modules::Status
    include Modules::Commands
    include Modules::Alarms
    include Modules::AggregatedStatus
    include Modules::MessageBuffer
    include Modules::SxlHints

    attr_reader :supervisor_id, :peer_key, :site, :message_buffer

    def initialize(options)
      super(options.merge(node: options[:site]))
      @primary_supervisor = options.fetch(:primary, true)
      @site = options[:site]
      @site_id = @site.site_id
      @peer_key = options[:peer_key]&.dup&.freeze
      @site_settings = @site.site_settings.clone
      @ip = options[:ip]
      @port = options[:port]
      @status_subscriptions = {}
      @sxls = configured_sxls
      @accepted_sxls = @sxls.dup
      @rejected_sxls = []
      initialize_message_buffer
    end

    def primary_supervisor?
      @primary_supervisor
    end

    def process_watchdog(message)
      if @site_settings['sync_clock_from_watchdog'] && primary_supervisor? && core_version && !core_3_3_0_or_newer?
        synchronize_clock(message)
      end
      super
    end

    def use_alarms?
      version = core_version || Schema.normalize_core_version(@site_settings['core_version'])
      return primary_supervisor? if version && version_meets_requirement?(version, ['>=3.2.0', '<3.3.0'])

      super
    end

    def clear
      super
      @supervisor_id = nil
    end

    # connect to the supervisor and initiate handshake supervisor
    def connect
      log "Connecting to supervisor at #{@ip}:#{@port}", level: :info
      begin_session
      self.state = :connecting
      opened = connect_tcp
      return opened if opened.failure?

      self.state = :connected
      @logger.unmute @ip, @port
      log "Connected to supervisor at #{@ip}:#{@port}", level: :info
      Result.success(self)
    end

    def stop_task
      super
      @last_status_sent = nil
    ensure
      @message_buffer.close
    end

    def connect_tcp
      @endpoint = IO::Endpoint.tcp(@ip, @port)

      # this timeout is a workaround for connect hanging on windows if the other side is not present yet
      timeout = @site_settings.dig('timeouts', 'connect') || 1.1
      task.with_timeout timeout do
        @socket = @endpoint.connect
      end
      delay = @site_settings.dig('intervals', 'after_connect')
      task.sleep delay if delay

      @stream = IO::Stream::Buffered.new(@socket)
      @protocol = @node.build_protocol(@stream)
      Result.success(self)
    rescue Errno::ECONNREFUSED => e # rescue to avoid log output
      log 'Connection refused', level: :warning
      failed_connection_result(e)
    rescue SystemCallError, SocketError, IOError, Async::TimeoutError => e
      failed_connection_result(e)
    end

    def failed_connection_result(error)
      Result.failure(
        :connection_failed,
        message: "Could not connect to supervisor at #{@ip}:#{@port}: #{error.message}",
        source: :transport,
        context: { ip: @ip, port: @port, session_id: @session_id },
        cause: error
      )
    end

    def handshake_complete
      sxl_summary = accepted_sxls.map { |item| "#{item['name']} #{item['version']}" }.join(', ')
      log "Connection to supervisor established, using core #{@core_version}, SXLs [#{sxl_summary}]",
          level: :info
      flush_message_buffer do
        super
        start_watchdog
        @initial_alarm_events = [] if core_3_3_0_or_newer?
        if core_3_3_0_or_newer? || @site_settings['send_after_connect']
          send_all_aggregated_status(buffer: false) unless core_3_3_0_or_newer?
          send_active_alarms(buffer: false) if use_alarms?
        end
      end
      synchronize_site_state if core_3_3_0_or_newer?
    ensure
      @initial_alarm_events = nil
    end

    def process_message(message)
      case message
      when StatusResponse, StatusUpdate, AggregatedStatus, AlarmIssue
        will_not_handle message
      when AggregatedStatusRequest
        process_aggregated_status_request message
      when CommandResponse
        process_command_response message
      when CommandRequest, StatusRequest, StatusSubscribe, StatusUnsubscribe,
           Alarm, AlarmAcknowledged, AlarmSuspend, AlarmResume, AlarmRequest
        handle_interface_request message
      else
        super
      end
    end

    def handle_interface_request(message)
      interface = sxl_interface_for message
      interface.validate_message! message
      interface.process_message message
    end

    def process_sxl_request(message)
      case message
      when CommandRequest
        process_command_request message
      when StatusRequest
        process_status_request message
      when StatusSubscribe
        process_status_subscribe message
      when StatusUnsubscribe
        process_status_unsubscribe message
      when Alarm, AlarmAcknowledged, AlarmSuspend, AlarmResume, AlarmRequest
        process_alarm message
      end
    end

    def acknowledged_first_ingoing(message)
      case message.type
      when 'Watchdog'
        if core_3_3_0_or_newer?
          send_component_list
        else
          handshake_complete
        end
      end
    end

    def version_accepted(message)
      log "Received Version message, using RSMP #{@core_version}", message: message, level: :log
      start_timer
      acknowledge message
      @version_determined = true
      send_watchdog
    end

    def process_version(message)
      return extraneous_version message if @version_determined

      check_core_version message
      validate_version! message, step: 'Response'
      check_sxl_version message
      @supervisor_id = -message.attribute('supervisorId') if core_3_3_0_or_newer?
      version_accepted message
    end

    def check_sxl_version(message)
      if core_3_3_0_or_newer?
        validate_sxl_response! message.sxls
        @accepted_sxls, @rejected_sxls = message.sxls.partition { |item| item['status'] == 'ok' }
        @use_alarms = message.attributes.fetch('useAlarms', true)
      else
        @accepted_sxls = [accepted_legacy_sxl(message)]
        @rejected_sxls = []
      end
      build_negotiated_sxl_interfaces
    end

    def main
      @site.main
    end

    private

    def synchronize_clock(message)
      clock.set(Time.iso8601(message.wire_timestamp('wTs')))
    rescue ArgumentError
      raise InvalidMessage, 'Invalid watchdog timestamp'
    end

    def accepted_legacy_sxl(message)
      primary = @initial_version_request ? @initial_version_request.sxls.first : @sxls.first
      raise HandshakeError, 'Legacy Version response received, but no SXL is configured' unless primary

      returned = message.attribute('SXL')
      unless RSMP::Schema.sanitize_version(returned) == primary['version']
        raise HandshakeError, "Supervisor returned SXL #{returned}, but the site offered #{primary['version']}"
      end

      validate_sxl_core!(primary)
      primary
    end

    def release_connection
      prune_unbuffered_status_subscriptions
    ensure
      super
    end
  end
end
