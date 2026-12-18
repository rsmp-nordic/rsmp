module RSMP
  # RSMP supervisor (server) that accepts site connections.
  class Supervisor < Node
    include Modules::Configuration
    include Modules::Connection
    include Modules::Sites

    attr_reader :core_version, :supervisor_settings, :proxies, :logger, :ready_condition

    attr_accessor :site_id_condition

    def initialize(options = {})
      handle_supervisor_settings(options[:supervisor_settings] || {})
      super
      @proxies = []
      @startup = Completion.new
      @ready_condition = Async::Notification.new
      @site_id_condition = Async::Notification.new
    end

    def site_id
      @supervisor_settings['site_id']
    end

    def client_role?
      @supervisor_settings['connection_role'] == 'client'
    end

    def server_role?
      !client_role?
    end

    def start(...)
      @startup = Completion.new if @task && !@task.running?
      super
    end

    def wait_for_startup(timeout: nil)
      @startup.wait(timeout: timeout)
    end

    def run
      return connect_to_sites if client_role?

      prepare_listener
      listener = @task.async do |task|
        task.annotate 'supervisor accept loop'
        listen(task)
      end
      listener.wait
    rescue StandardError => e
      @startup.crash(e) unless @startup.resolved?
      raise
    ensure
      listener.cancel if listener&.running?
      @endpoint = nil
      @startup.fail(:cancelled, source: :local, message: 'Supervisor stopped during startup') unless @startup.resolved?
    end

    def prepare_listener
      log "Starting supervisor on port #{@supervisor_settings['port']}", level: :info, timestamp: @clock.now
      @endpoint = @listen_endpoint || IO::Endpoint.tcp(@supervisor_settings['ip'], @supervisor_settings['port'])
    end

    def connect_to_sites
      log 'Starting supervisor in client connection role',
          level: :info,
          timestamp: @clock.now
      build_outbound_proxies
      barrier = Async::Barrier.new(parent: @task)
      @proxies.each { |proxy| proxy.start(parent: barrier) }
      startup_complete
      barrier.wait
    ensure
      barrier.cancel if barrier && !barrier.empty?
    end

    def build_outbound_proxies
      site_entries = (@supervisor_settings['sites'] || {}).except('default')
      site_entries.each_key do |site_id|
        merged_settings = site_id_to_site_setting(site_id)
        merged_settings.fetch('supervisors', []).each do |endpoint|
          @proxies << SiteProxy.new({
                                      supervisor: self,
                                      task: @task,
                                      settings: @supervisor_settings,
                                      site_id: site_id,
                                      site_settings: merged_settings,
                                      ip: endpoint['ip'],
                                      port: endpoint['port'],
                                      logger: @logger,
                                      archive: @archive,
                                      collect: @collect
                                    })
        end
      end
    end

    # stop
    def stop
      log "Stopping supervisor #{@supervisor_settings['site_id']}", level: :info

      super
    end

    def build_proxy(settings)
      SiteProxy.new settings
    end

    def self.build_id_from_ip_port(ip, port)
      Digest::MD5.hexdigest("#{ip}:#{port}")[0..8]
    end

    private

    def listen(task)
      @endpoint.accept { |socket| handle_connection(socket) }
    rescue SystemCallError, SocketError => e
      ip, port = @supervisor_settings.values_at('ip', 'port')
      reason = e.is_a?(Errno::EADDRINUSE) ? 'Address already in use.' : e.message
      @startup.fail(
        :listen_failed,
        source: :local, cause: e, context: { ip: ip, port: port },
        message: "Cannot start supervisor on #{ip}:#{port}. #{reason}"
      )
    else
      startup_complete
      task.wait_all
    end

    def startup_complete
      @startup.succeed
      @ready_condition.signal
    end
  end
end
