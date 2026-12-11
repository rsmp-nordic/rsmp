module RSMP
  class Proxy
    module Modules
      # Runs accepted sessions once and reconnects outbound peers according to their settings.
      module PeerConnection
        def run
          @protocol ? run_accepted_connection : run_outbound_connection
        end

        def run_accepted_connection
          run_connection_session(accepted: true) { start_handshake }
        end

        def run_outbound_connection
          loop do
            prepare_outbound_connection
            run_connection_session { start_handshake }
            break unless reconnect_delay?
          end
        end

        def prepare_outbound_connection; end

        def start_handshake; end
      end

      # Owns one connection session and translates expected termination into
      # lifecycle events without swallowing unexpected task exceptions.
      module Lifecycle
        def disconnect
          close(reason: :local_stop)
          Result.success(self)
        end

        def disconnect!
          disconnect.value!
        end

        def connect!
          connect.value!
        end

        def run_connection_session(accepted: false)
          if accepted
            begin_session
            self.state = :connected
          end
          accepted_at = @connection_info&.dig(:accepted_at) if accepted
          with_handshake_deadline(accepted_at) do
            unless accepted
              result = connect
              return publish_connection_attempt_failure(result.failure) if result.failure?
            end
            start_reader
            yield if block_given?
            close_from_result(wait_for_reader)
          end
        rescue HandshakeTimeout => e
          handshake_timed_out(e)
        ensure
          close(reason: $ERROR_INFO ? :internal_failure : :peer_closed)
        end

        def wait_for_reader
          wait_for_session
        end

        def reconnect_delay?
          interval = @site_settings.fetch('intervals', {}).fetch('reconnect', Options::DEFAULT_RECONNECT_INTERVAL)
          return false if [false, :no].include?(interval)

          log "Will try to reconnect again every #{interval} seconds...", level: :info
          @logger.mute @ip, @port
          @task.sleep interval
          true
        end

        def begin_session
          clear
          @session_id += 1
          @session_closed = false
          @collector.start if @collector && !receivers.include?(@collector)
          @session_id
        end

        def close(reason: :peer_closed, failure: nil, session_id: @session_id)
          return if session_id != @session_id || @session_closed

          @session_closed = true
          begin
            release_connection
          ensure
            publish_connection_end(reason, failure, session_id)
          end
        end

        def stop_subtasks
          stop_session_tasks
        ensure
          clear
          super
        end

        def stop_timer
          current = Async::Task.current?
          @timer&.cancel unless @timer.equal?(current)
        ensure
          @timer = nil
        end

        def stop_reader
          current = Async::Task.current?
          @reader&.cancel unless @reader.equal?(current)
        ensure
          @reader = nil
        end

        def close_stream
          @stream&.close
        ensure
          @stream = nil
          @protocol = nil
        end

        def close_socket
          @socket&.close
        ensure
          @socket = nil
        end

        def stop_task
          close(reason: :local_stop)
        ensure
          super
        end

        def distribute_event(event)
          super
          @node&.publish_event(event)
          event
        end

        def connection_end_failure(reason)
          local = reason == :local_stop
          Failure.new(
            code: local ? :cancelled : :disconnected,
            message: "Connection ended (#{reason})",
            source: local ? :local : :connection,
            context: { reason: reason, session_id: @session_id }
          )
        end

        def close_from_result(result)
          return close(reason: :peer_closed) if result.nil? || result.success?

          reason = result.failure.context[:reason] || :transport_failure
          close(reason: reason, failure: result.failure)
        end

        def publish_connection_attempt_failure(failure)
          log failure.message, level: :warning
          distribute_event(
            Event.new(
              type: :connection_attempt_failed,
              source: self,
              session_id: @session_id,
              failure: failure
            )
          )
        end

        private

        def release_connection
          begin
            self.state = :disconnected
            log 'Closing connection', level: :warning
          ensure
            close_transport
          end
        ensure
          stop_session_tasks
        end

        def close_transport
          close_stream
        ensure
          close_socket
        end

        def stop_session_tasks
          stop_reader
        ensure
          stop_timer
        end

        def handshake_timed_out(error)
          failure = Failure.new(code: :handshake_timeout, source: :timeout, message: error.message, cause: error)
          if session_active?
            close(reason: :handshake_timeout, failure: failure)
          else
            publish_connection_attempt_failure(failure)
          end
        end

        def with_handshake_deadline(accepted_at)
          timeout = @site_settings&.dig('timeouts', 'ready') || Options::DEFAULT_READY_TIMEOUT
          remaining = accepted_at ? timeout - (Async::Clock.now - accepted_at) : timeout
          raise HandshakeTimeout, 'Connection establishment timed out' unless remaining.positive?

          @task.with_timeout(remaining, HandshakeTimeout, 'Connection establishment timed out') do |timer|
            @handshake_timer = timer
            yield
          end
        ensure
          @handshake_timer = nil
        end

        def publish_connection_end(reason, failure, session_id)
          failure ||= connection_end_failure(reason)
          distribute_event(
            Event.new(
              type: :connection_ended,
              source: self,
              session_id: session_id,
              failure: failure,
              context: { reason: reason }
            )
          )
        end
      end
    end
  end
end
