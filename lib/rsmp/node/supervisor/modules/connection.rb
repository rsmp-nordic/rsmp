module RSMP
  class Supervisor < Node
    module Modules
      # Handles incoming connections from sites
      module Connection
        def handle_connection(socket)
          remote_port = socket.remote_address.ip_port
          remote_hostname = socket.remote_address.ip_address
          remote_ip = socket.remote_address.ip_address

          info = { ip: remote_ip, port: remote_port, hostname: remote_hostname, now: Clock.now, accepted_at: Async::Clock.now }
          if accept? socket, info
            accept_connection socket, info
          else
            reject_connection socket, info
          end
        rescue ConnectionError, HandshakeError => e
          report_connection_rejection(e, remote_ip, remote_port)
        ensure
          close socket, info
        end

        def report_connection_rejection(error, remote_ip, remote_port)
          log "Rejected connection from #{remote_ip}:#{remote_port}, #{error}", level: :warning
          code = case error
                 when HandshakeTimeout then :handshake_timeout
                 when HandshakeError then :handshake_failed
                 else :connection_rejected
                 end
          failure = Failure.new(
            code: code,
            message: error.message,
            source: error.is_a?(HandshakeTimeout) ? :timeout : :peer,
            context: { ip: remote_ip, port: remote_port }
          )
          publish_event(
            Event.new(
              type: :connection_rejected,
              source: self,
              failure: failure,
              context: { ip: remote_ip, port: remote_port }
            )
          )
        end

        def accept?(_socket, _info)
          true
        end

        def format_ip_and_port(info)
          if @logger.settings['hide_ip_and_port']
            '********'
          else
            "#{info[:ip]}:#{info[:port]}"
          end
        end

        def authorize_ip(ip)
          return if @supervisor_settings['ips'] == 'all'
          return if @supervisor_settings['ips'].include? ip

          raise ConnectionError, 'default ip not allowed'
        end

        def check_max_sites
          max = @supervisor_settings['max_sites']
          return unless max
          return unless @proxies.count(&:connected?) >= max

          raise ConnectionError, "maximum of #{max} sites already connected"
        end

        def build_proxy_settings(socket, info)
          stream = IO::Stream::Buffered.new(socket)
          protocol = build_protocol(stream)
          site_id = retrieve_site_id(protocol)
          site_settings = site_id_to_site_setting site_id

          {
            supervisor: self,
            ip: info[:ip],
            port: info[:port],
            task: @task,
            collect: @collect,
            socket: socket,
            stream: stream,
            protocol: protocol,
            info: info,
            logger: @logger,
            archive: @archive,
            site_id: site_id,
            site_settings: site_settings
          }
        end

        def reject_initial_version(protocol, attributes, error)
          return unless attributes.is_a?(Hash) && Message.valid_m_id?(attributes['mId'])
          return unless attributes['mType'] == 'rSMsg' && attributes['type'].is_a?(String)
          return if %w[MessageAck MessageNotAck].include?(attributes['type'])

          protocol.write_lines(JSON.generate('mType' => 'rSMsg', 'type' => 'MessageNotAck',
                                             'oMId' => attributes['mId'], 'rea' => error.message))
        rescue Errno::EPIPE, Errno::ECONNRESET, Errno::ECONNABORTED
          nil
        end

        def retrieve_site_id(protocol)
          json = protocol.peek_line
          raise HandshakeError, 'Connection closed before the first Version frame' unless json

          attributes = Message.parse_attributes(json)
          initial_site_id(attributes)
        rescue Protocol::FrameTimeout => e
          raise HandshakeTimeout, e.message
        rescue InvalidPacket, MalformedMessage, Protocol::FrameError => e
          reject_initial_version(protocol, attributes, e)
          raise HandshakeError, e.message
        rescue Errno::ECONNRESET, Errno::ECONNABORTED => e
          raise ConnectionError, e.message
        end

        def initial_site_id(attributes)
          Message.validate_message_type(attributes)
          raise MalformedMessage, 'Expected Version as the first frame' unless attributes['type'] == 'Version'

          ids = attributes['siteId']
          unless ids.is_a?(Array) && ids.first.is_a?(Hash) && ids.first['sId'].is_a?(String)
            raise MalformedMessage, 'Invalid siteId in Version request'
          end

          ids.first['sId']
        end

        def setup_proxy(settings, id)
          proxy = @proxies.find { |site| site.site_id == id }
          raise ConnectionError, "Site #{id} already connected from port #{proxy.port}" if proxy&.task&.running?

          check_max_sites
          if proxy
            proxy.revive settings
          else
            proxy = build_proxy settings
            @proxies.push proxy
          end
          proxy
        end

        def validate_and_start_proxy(proxy, _protocol)
          proxy.setup_site_settings

          proxy.start
          proxy.wait
        ensure
          proxy_type = proxy ? proxy.class.name.split('::').last : 'SiteProxy'
          log "Created #{proxy_type} for site #{proxy&.site_id}", level: :debug
        end

        def accept_connection(socket, info)
          log "Site connected from #{format_ip_and_port(info)}",
              ip: info[:ip],
              port: info[:port],
              level: :info,
              timestamp: Clock.now

          authorize_ip info[:ip]

          timeout = @supervisor_settings.dig('default', 'timeouts', 'ready')
          settings = Async::Task.current.with_timeout(timeout, HandshakeTimeout, 'Timed out waiting for Version') do
            build_proxy_settings(socket, info)
          end
          id = settings[:site_id]
          proxy = setup_proxy(settings, id)

          validate_and_start_proxy(proxy, settings[:protocol])
        ensure
          site_ids_changed
          stop if @supervisor_settings['one_shot']
        end

        def reject_connection(_socket, info)
          log 'Site rejected', ip: info[:ip], level: :info
        end

        def close(socket, info)
          shutdown_socket(socket)

          if info
            log "Connection to #{format_ip_and_port(info)} closed", ip: info[:ip], level: :info, timestamp: Clock.now
          else
            log 'Connection closed', level: :info, timestamp: Clock.now
          end
        end

        def shutdown_socket(socket)
          # A reader may still be waiting on this socket during task cancellation.
          # Explicitly shut down TCP before close so the peer sees EOF immediately.
          socket.shutdown(Socket::SHUT_RDWR) unless socket.closed?
        rescue Errno::ENOTCONN, Errno::ECONNRESET
          # The peer has already disconnected; still release the local descriptor.
        ensure
          socket.close
        end
      end
    end
  end
end
