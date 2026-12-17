module RSMP
  # Connection management for supervisor-side site proxies.
  module SiteProxyConnection
    include Proxy::Modules::PeerConnection

    def prepare_outbound_connection
      setup_site_settings
    end

    def connect
      log "Connecting to site #{@site_id} at #{@ip}:#{@port}", level: :info
      begin_session
      self.state = :connecting
      opened = open_socket
      return opened if opened.failure?

      self.state = :connected
      @logger.unmute @ip, @port
      log "Connected to site #{@site_id} at #{@ip}:#{@port}", level: :info
      Result.success(self)
    end

    def open_socket
      endpoint = IO::Endpoint.tcp(@ip, @port)
      timeout = @site_settings.dig('timeouts', 'connect') || 1.1
      task.with_timeout(timeout) { @socket = endpoint.connect }
      @stream = IO::Stream::Buffered.new(@socket)
      @protocol = @node.build_protocol(@stream)
      Result.success(self)
    rescue SystemCallError, SocketError, IOError, Async::TimeoutError => e
      Result.failure(
        :connection_failed,
        message: "Could not connect to site #{@site_id} at #{@ip}:#{@port}: #{e.message}",
        source: :transport,
        context: { ip: @ip, port: @port, session_id: @session_id },
        cause: e
      )
    end
  end
end
