module RSMP
  class SupervisorProxy < Proxy
    module Modules
      # Alarm handling
      module Alarms
        def send_active_alarms(buffer: true)
          @site.components.each_pair do |_c_id, component|
            component.alarms.each_pair do |_alarm_code, alarm_state|
              next unless alarm_state.active || core_3_3_0_or_newer?

              alarm = AlarmIssue.new(alarm_state.to_hash.merge('aSp' => 'Issue'))
              next if core_3_3_0_or_newer? && !sxl_message_allowed?(alarm)

              delivery = send_generated_message(alarm, buffer: buffer)
              @initial_alarm_events << alarm_event_key(alarm) if @initial_alarm_events && delivery.success?
            end
          end
        end

        def alarm_event_key(message)
          message.attributes.except('mId', 'ntsOId', 'xNId')
        end

        def process_alarm(message)
          case message
          when AlarmAcknowledge
            handle_alarm_acknowledge message
          when AlarmSuspend
            handle_alarm_suspend message
          when AlarmResume
            handle_alarm_resume message
          when AlarmRequest
            handle_alarm_request message
          else
            dont_acknowledge message, 'Invalid alarm message type'
          end
        end

        def handle_alarm_acknowledge(message)
          component_id = message.attributes['cId']
          component = @site.find_component component_id
          alarm_code = message.attribute('aCId')
          log "Received #{message.type} #{alarm_code} acknowledgement", message: message, level: :log
          acknowledge message
          component.acknowledge_alarm alarm_code
        end

        def handle_alarm_suspend(message)
          component_id = message.attributes['cId']
          component = @site.find_component component_id
          alarm_code = message.attribute('aCId')
          log "Received #{message.type} #{alarm_code} suspend", message: message, level: :log
          acknowledge message
          component.suspend_alarm alarm_code
        end

        def handle_alarm_resume(message)
          component_id = message.attributes['cId']
          component = @site.find_component component_id
          alarm_code = message.attribute('aCId')
          log "Received #{message.type} #{alarm_code} resume", message: message, level: :log
          acknowledge message
          component.resume_alarm alarm_code
        end

        def handle_alarm_request(message)
          log "Received #{message.type}", message: message, level: :log
          acknowledge message
          send_active_alarms
        end
      end
    end
  end
end
