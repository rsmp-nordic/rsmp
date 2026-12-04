module RSMP
  class SiteProxy < Proxy
    module Modules
      # Handles status requests, responses, subscriptions and updates
      module Status
        def clear
          super
          @pending_status_unsubscriptions = {}
        end

        def process_not_ack(message)
          @pending_status_unsubscriptions.delete(message.attribute('oMId'))
          super
        end

        # Build and send a StatusRequest. Returns Result<StatusRequest>.
        def request_status(status_list, component: nil, m_id: nil, validate: true)
          readiness = validate_ready 'request status'
          return readiness if readiness.failure?

          component ||= main.c_id
          m_id ||= RSMP::Message.make_m_id

          list = RSMP::StatusList.new(status_list)

          # additional items can be used when verifying the response,
          # but must be removed from the request
          request_list = list.map { |item| item.slice('sCI', 'n') }

          message = RSMP::StatusRequest.new({
                                              'cId' => component,
                                              'sS' => request_list,
                                              'mId' => m_id
                                            })
          apply_nts_message_attributes message
          send_message(message, validate: validate).map(&:message)
        end

        def request_status!(...)
          request_status(...).value!
        end

        # Build, send a StatusRequest and collect the StatusResponse. Returns Result<Exchange>.
        def request_status_and_collect(status_list, within:, component: nil, m_id: nil, validate: true)
          readiness = validate_ready 'request status'
          return readiness if readiness.failure?

          component ||= main.c_id
          m_id ||= RSMP::Message.make_m_id

          list = RSMP::StatusList.new(status_list)

          # additional items can be used when verifying the response,
          # but must be removed from the request
          request_list = list.map { |item| item.slice('sCI', 'n') }

          message = RSMP::StatusRequest.new({
                                              'cId' => component,
                                              'sS' => request_list,
                                              'mId' => m_id
                                            })
          apply_nts_message_attributes message
          collector = StatusCollector.new(self, list.to_a, timeout: within, m_id: m_id,
                                                           component: component, updates: false)
          send_message_and_collect(message, collector, validate: validate)
        end

        def request_status_and_collect!(...)
          request_status_and_collect(...).value!
        end

        def process_status_response(message)
          component = find_component message.attribute('cId')
          component.store_status message
          log "Received #{message.type}", message: message, level: :log
          acknowledge message
        end

        def ensure_subscription_path(component_id, code, name)
          @status_subscriptions[component_id] ||= {}
          @status_subscriptions[component_id][code] ||= {}
          @status_subscriptions[component_id][code][name] ||= {}
        end

        def update_subscription(component_id, subscribe_list)
          subscribe_list.each do |item|
            code = item['sCI']
            name = item['n']
            ensure_subscription_path(component_id, code, name)
            # Replace the record so an older unsubscribe ACK cannot remove it.
            @status_subscriptions[component_id][code][name] = item.slice('uRt', 'sOc')
          end
        end

        # Build and send a StatusSubscribe. Returns Result<StatusSubscribe>.
        def subscribe_to_status(status_list, component: nil, m_id: nil, validate: true)
          readiness = validate_ready 'subscribe to status'
          return readiness if readiness.failure?

          component ||= main.c_id
          m_id ||= RSMP::Message.make_m_id

          list = RSMP::StatusList.new(status_list)
          subscribe_list = list.map { |item| item.slice('sCI', 'n', 'uRt', 'sOc') }

          update_subscription(component, subscribe_list)
          find_component component

          message = RSMP::StatusSubscribe.new({
                                                'cId' => component,
                                                'sS' => subscribe_list,
                                                'mId' => m_id
                                              })
          apply_nts_message_attributes message
          send_message(message, validate: validate).map(&:message)
        end

        def subscribe_to_status!(...)
          subscribe_to_status(...).value!
        end

        # Build, send a StatusSubscribe and collect the first matching status update. Returns Result<Exchange>.
        def subscribe_to_status_and_collect(status_list, within:, component: nil, m_id: nil, validate: true)
          readiness = validate_ready 'subscribe to status'
          return readiness if readiness.failure?

          component ||= main.c_id
          m_id ||= RSMP::Message.make_m_id

          list = RSMP::StatusList.new(status_list)
          subscribe_list = list.map { |item| item.slice('sCI', 'n', 'uRt', 'sOc') }

          update_subscription(component, subscribe_list)
          find_component component

          message = RSMP::StatusSubscribe.new({
                                                'cId' => component,
                                                'sS' => subscribe_list,
                                                'mId' => m_id
                                              })
          apply_nts_message_attributes message
          collector = StatusCollector.new(self, list.to_a, timeout: within, m_id: m_id,
                                                           component: component, responses: false)
          send_message_and_collect(message, collector, validate: validate)
        end

        def subscribe_to_status_and_collect!(...)
          subscribe_to_status_and_collect(...).value!
        end

        def remove_subscription_item(component_id, code, name)
          return unless @status_subscriptions.dig(component_id, code, name)

          @status_subscriptions[component_id][code].delete name
          @status_subscriptions[component_id].delete(code) if @status_subscriptions[component_id][code].empty?
          @status_subscriptions.delete(component_id) if @status_subscriptions[component_id].empty?
        end

        def unsubscribe_to_status(status_list, component: nil, validate: nil)
          component ||= main.c_id

          # Local subscription state must be cleaned up even when the peer has
          # already disconnected. In that case there is nothing left to send.
          unless ready?
            status_list.each do |item|
              remove_subscription_item(component, item['sCI'], item['n'])
            end
            return Result.success(nil)
          end

          message = RSMP::StatusUnsubscribe.new({
                                                  'cId' => component,
                                                  'sS' => status_list
                                                })
          apply_nts_message_attributes message
          track_status_unsubscribe(message)
          delivery = send_message(message, validate: validate)
          delivery.map(&:message)
        ensure
          @pending_status_unsubscriptions.delete(message.m_id) if message && !delivery&.success?
        end

        def track_status_unsubscribe(message)
          component = message.attribute('cId')
          @pending_status_unsubscriptions[message.m_id] = message.attribute('sS').map do |item|
            code = item['sCI']
            name = item['n']
            [code, name, @status_subscriptions.dig(component, code, name)]
          end
        end

        def status_unsubscribe_acknowledged(original)
          component = original.attribute('cId')
          subscriptions = @pending_status_unsubscriptions.delete(original.m_id)
          return unless subscriptions

          subscriptions.each do |code, name, subscription|
            next unless @status_subscriptions.dig(component, code, name).equal?(subscription)

            remove_subscription_item(component, code, name)
          end
        end

        def unsubscribe_to_status!(...)
          unsubscribe_to_status(...).value!
        end

        # unsubscribes to all statuses (with all attributes) defined in the used SXL
        def unsubscribe_from_all(component: nil)
          component ||= main.c_id
          catalogue = accepted_sxls.each_with_object({}) do |sxl, memo|
            version = RSMP::Schema.sanitize_version(sxl['version'].to_s)
            memo.merge! RSMP::Schema.status_catalogue(sxl['name'], version)
          end
          status_list = catalogue.flat_map do |status_code_id, names|
            names.map { |name| { 'sCI' => status_code_id.to_s, 'n' => name.to_s } }
          end
          unsubscribe_to_status status_list, component: component
        end

        def process_status_update(message)
          component = find_component message.attribute('cId')
          component.check_repeat_values message, @status_subscriptions
          component.store_status message
          log "Received #{message.type}", message: message, level: :log
          acknowledge message
        end
      end
    end
  end
end
