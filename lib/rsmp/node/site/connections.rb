module RSMP
  # Connection handling for site instances.
  module SiteConnections
    def build_proxies
      return if server_role?

      @site_settings['supervisors'].each do |supervisor_settings|
        @proxies << SupervisorProxy.new(supervisor_proxy_options(supervisor_settings))
      end
    end

    def listen_for_supervisors(parent:)
      ip = @site_settings['ip'] || '0.0.0.0'
      port = @site_settings['port']
      log "Starting #{site_type_name} listener on #{ip}:#{port}", level: :info, timestamp: @clock.now
      @endpoint = @listen_endpoint || IO::Endpoint.tcp(ip, port)
      @accept_task = parent.async do |task|
        task.annotate 'site accept loop'
        accept_supervisor_connections
      end

      @ready_condition.signal
      @accept_task
    end

    def accept_supervisor_connections
      @endpoint.accept do |socket|
        accept_supervisor_connection socket
      end
      Async::Task.current.wait_all
    end

    # Override when a listener can identify a logical supervisor before Version exchange.
    def supervisor_peer_key(_socket); end

    def accept_supervisor_connection(socket, peer_key: supervisor_peer_key(socket))
      remote_port = socket.remote_address.ip_port
      remote_ip = socket.remote_address.ip_address
      proxy = incoming_supervisor(remote_ip, peer_key)
      return socket.close if proxy&.task&.running?

      options = accepted_supervisor_options(socket, remote_ip, remote_port).merge(peer_key: peer_key)
      if proxy
        proxy.attach_transport(options)
      else
        proxy = SupervisorProxy.new(options)
        @proxies << proxy
      end
      proxy.start
      @proxies_condition.signal
      proxy.wait
    end

    def connect_to_supervisor(task, supervisor_settings)
      proxy = SupervisorProxy.new(supervisor_proxy_options(supervisor_settings))
      proxy.start(parent: task)
      @proxies << proxy
      @proxies_condition.signal
      proxy
    end

    def wait_for_supervisor(ip, timeout:, **filters)
      supervisor = find_supervisor(ip, **filters)
      return Result.success(supervisor) if supervisor

      wait_for_condition(@proxies_condition, timeout: timeout) { find_supervisor(ip, **filters) }
        .map { |proxy| proxy }
    end

    def wait_for_supervisor!(ip, timeout:, **filters)
      result = wait_for_supervisor(ip, timeout: timeout, **filters)
      return result.value! if result.success?

      failure = result.failure.with(message: "Supervisor '#{ip}' did not connect within #{timeout}s")
      Result.failure(failure: failure).value!
    end

    def find_supervisor(ip, port: nil, peer_key: nil)
      @proxies.find do |supervisor|
        next if port && supervisor.port != port
        next if peer_key && supervisor.peer_key != peer_key

        (ip == :any || supervisor.ip == ip) && (!server_role? || supervisor.connected?)
      end
    end

    private

    def incoming_supervisor(ip, key)
      return @proxies.find { |peer| peer.peer_key == key } if key

      @proxies.find { |peer| peer.peer_key.nil? && peer.ip == ip }
    end

    def supervisor_proxy_options(supervisor_settings)
      {
        site: self,
        task: @task,
        settings: @site_settings,
        ip: supervisor_settings['ip'],
        port: supervisor_settings['port'],
        logger: @logger,
        archive: @archive,
        collect: @collect
      }
    end

    def accepted_supervisor_options(socket, remote_ip, remote_port)
      stream = IO::Stream::Buffered.new(socket)
      supervisor_proxy_options('ip' => remote_ip, 'port' => remote_port).merge(
        socket: socket,
        stream: stream,
        protocol: build_protocol(stream),
        info: { ip: remote_ip, port: remote_port, hostname: remote_ip, now: Clock.now, accepted_at: Async::Clock.now }
      )
    end
  end
end
