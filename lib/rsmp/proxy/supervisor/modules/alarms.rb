module RSMP
  class SupervisorProxy < Proxy
    module Modules
      # Alarm handling
      module Alarms
        def send_active_alarms(buffer: true)
          return unless use_alarms?

          all_states = core_version && version_meets_requirement?(core_version, '>=3.1.4')
          states = @site.components.each_value.flat_map { |component| initial_alarm_states(component, all_states) }
          states.each { |state| send_initial_alarm(state, buffer: buffer) }
        end

        def send_initial_alarm(state, buffer:)
          return unless RSMP::Schema.matching_sxl_schemas(schemas, :alarms, [state.code], {}).one?

          alarm = AlarmIssue.new(state.to_hash)
          delivery = send_generated_message(alarm, buffer: buffer)
          @initial_alarm_events << alarm_event_key(alarm) if @initial_alarm_events && delivery.success?
        end

        def initial_alarm_states(component, all_states)
          return component.alarms.values.select { |state| state.active || state.suspended } unless all_states

          declared_alarms(component).each_pair { |code, definition| alarm_state(component, code, definition) }
          component.alarms.values
        end

        def declared_alarms(component)
          sxl_interfaces.each_value.with_object({}) do |interface, definitions|
            definitions.merge!(interface.alarm_definitions(component))
          end
        end

        def alarm_state(component, code, definition)
          component.alarms[code] || (definition && component.get_alarm_state(
            code, priority: definition['priority'], category: definition['category'], rvs: definition['rvs'],
                  timestamp: component.now
          ))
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
          component = @site.find_component(message.attribute('cId'), build: false)
          raise UnknownComponent, "Unknown alarm component #{message.attribute('cId')}" unless component

          code = message.attribute('aCId')
          state = alarm_state(component, code, declared_alarms(component)[code])
          raise MessageRejected, "Unknown alarm #{code} on #{component.c_id}" unless state

          acknowledge message
          send_generated_message(AlarmIssue.new(state.to_hash)) if use_alarms?
        end
      end
    end
  end
end
