module RSMP
  class SupervisorProxy < Proxy
    module Modules
      # Outage buffering and ordered replay of site-originated messages.
      module MessageBuffer
        def initialize_message_buffer
          endpoint = @site.server_role? ? [@ip] : [@ip, @port]
          endpoint = [{ 'peer' => @peer_key }] if @peer_key
          @message_buffer = OutgoingBuffer.new(directory: message_buffer_directory, peer: [@site.site_id, *endpoint],
                                               limit: message_buffer_max_messages)
          @replay_finished = Async::Notification.new
        end

        def send_message(message, reason = nil, validate: true, force: false, buffer: true)
          if buffer && replay_blocks?(message)
            flush_message_buffer unless @replay_fiber
            @replay_finished.wait if @replay_fiber && @replay_fiber != Fiber.current && !fully_bufferable?(message)
            return buffer_or_fail(message, buffer: true) if @replay_pending
          end
          super
        end

        def replay_blocks?(message)
          @replay_pending && ready? && site_originated_buffer_candidate?(message)
        end

        def fully_bufferable?(message)
          !message.is_a?(StatusUpdate) || message.attributes['sS'].all? do |item|
            status_buffer_selector?(message.attributes['cId'], item)
          end
        end

        def message_buffer_settings
          @site_settings['message_buffer'] || {}
        end

        def message_buffer_directory
          return ':memory:' unless message_buffer_settings['persistent']

          message_buffer_settings.fetch('directory') { OutgoingBuffer.default_directory }
        end

        def message_buffer_max_messages
          message_buffer_settings['max_messages'] || 10_000
        end

        def status_buffer_selectors
          return message_buffer_settings['statuses'] if message_buffer_settings.key? 'statuses'

          []
        end

        def status_buffer_selector?(component_id, status)
          selectors = status_buffer_selectors
          return true if selectors == true
          return false unless selectors.is_a?(Array)

          selectors.any? { |selector| status_buffer_selector_matches?(selector, component_id, status) }
        end

        def status_buffer_selector_matches?(selector, component_id, status)
          selector = selector.transform_keys(&:to_s)
          component_matches = !selector['cId'] || selector['cId'] == component_id
          code_matches = !selector['sCI'] || selector['sCI'] == status['sCI']
          name_matches = !selector['n'] || selector['n'] == status['n']
          component_matches && code_matches && name_matches
        end

        def clone_message(message, attributes = message.attributes)
          message.class.new(JSON.parse(JSON.generate(attributes)))
        end

        def site_originated_buffer_candidate?(message)
          message.is_a?(RSMP::AggregatedStatus) ||
            message.is_a?(RSMP::AlarmIssue) ||
            message.is_a?(RSMP::AlarmSuspended) ||
            message.is_a?(RSMP::AlarmResumed) ||
            message.is_a?(RSMP::AlarmAcknowledged) ||
            message.is_a?(RSMP::StatusUpdate)
        end

        def prepare_status_update_for_buffer(message, core_version:, for_send:)
          attributes = JSON.parse(JSON.generate(message.attributes))
          component_id = attributes['cId']
          attributes['sS'] = attributes['sS'].select { |status| status_buffer_selector?(component_id, status) }
          return if attributes['sS'].empty?

          prepare_replayed_statuses(attributes['sS'], core_version) if for_send && core_version
          clone_message message, attributes
        end

        def prepare_replayed_statuses(items, core_version)
          age_readings = version_meets_requirement?(core_version, '>=3.2.0')
          items.each do |status|
            case status['q']
            when 'recent'
              status['q'] = 'old' if age_readings
            when 'unknown', 'undefined'
              status['s'] = nil unless core_version == '3.1.2'
            end
          end
        end

        def normalize_aggregated_status_buffer(states, core_version)
          if version_meets_requirement?(core_version, '<=3.1.2')
            states.map { |item| item == true || item.to_s == 'true' ? 'true' : 'false' }
          else
            states.map { |item| item == true || item.to_s == 'true' }
          end
        end

        def prepare_aggregated_status_for_buffer(message, core_version:, for_send:)
          attributes = JSON.parse(JSON.generate(message.attributes))
          if for_send && core_version && attributes['se']
            attributes['se'] = normalize_aggregated_status_buffer(attributes['se'], core_version)
          end
          clone_message message, attributes
        end

        def prepare_message_for_buffer(message, core_version: @core_version, for_send: false)
          return unless site_originated_buffer_candidate? message
          return unless sxl_message_allowed?(message)
          return false if message.is_a?(RSMP::StatusUpdate) && status_buffer_selectors == false
          return false if message.is_a?(RSMP::Alarm) && !use_alarms?

          if message.is_a? RSMP::AggregatedStatus
            prepare_aggregated_status_for_buffer message, core_version: core_version, for_send: for_send
          elsif message.is_a? RSMP::StatusUpdate
            prepare_status_update_for_buffer message, core_version: core_version, for_send: for_send
          else
            clone_message message
          end
        end

        def buffer_message(message)
          prepared = prepare_message_for_buffer message, core_version: @core_version
          if prepared
            enqueue_buffered_message prepared
          elsif site_originated_buffer_candidate? message
            log "Discarded #{message.type}; it is not configured for buffering", message: message, level: :warning
            nil
          else
            super
          end
        end

        def enqueue_buffered_message(message)
          @message_buffer.store(message).each do |dropped|
            log "Dropped buffered #{dropped.type}; message buffer is full", message: dropped, level: :warning
          end
          log "Buffered #{message.type}; #{@message_buffer.size} message(s) queued", message: message, level: :warning
          message
        end

        def flush_message_buffer
          return if @replay_fiber

          @replay_fiber = Fiber.current
          @replay_pending = true
          begin
            yield if block_given?
            while (entry = @message_buffer.first_entry)
              return unless flush_buffered_message?(entry.message)

              @message_buffer.remove(entry.id)
            end
            @replay_pending = false
          ensure
            @replay_fiber = nil
            @replay_finished.signal
          end
        end

        def flush_buffered_message?(message)
          if core_3_3_0_or_newer? && message.is_a?(Alarm) && @initial_alarm_events&.include?(alarm_event_key(message))
            return true
          end

          prepared = prepare_message_for_buffer message, core_version: @core_version, for_send: true
          return true unless prepared

          result = send_message(prepared, 'from buffer', buffer: false)
          return true if result.success?

          log "Stopped sending buffered messages (#{result.failure.code}); " \
              "#{@message_buffer.size} message(s) remain queued", level: :warning
          false
        end
      end
    end
  end
end
