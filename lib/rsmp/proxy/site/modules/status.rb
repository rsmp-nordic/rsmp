require_relative 'status_waits'

module RSMP
  class SiteProxy < Proxy
    module Modules
      # Handles status requests, responses, subscriptions and updates
      module Status
        include StatusWaits

        PendingStatusChange = Data.define(:component, :items, :temporary)

        def clear
          super
          @status_waits&.each_pair { |key, wait| remove_subscription_item(*key) unless wait.persistent }
          @pending_status_changes = {}
          @status_waits = {}
          @status_wait_ids = Set.new
        end

        def process_not_ack(message)
          change = @pending_status_changes.delete(message.attribute('oMId'))
          super.tap { settle_status_change(change) }
        end

        # Build and send a StatusRequest. Returns Result<StatusRequest>.
        def request_status(status_list, component: nil, m_id: nil, validate: true)
          readiness = validate_ready 'request status'
          return readiness if readiness.failure?

          component ||= main&.c_id
          return missing_component_result unless component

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

          component ||= main&.c_id
          return missing_component_result unless component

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
          component = component_for_response(message, 'sS', 'q' => 'undefined', 's' => nil)
          component&.store_status(message)
          log "Received #{message.type}", message: message, level: :log
          acknowledge message
        end

        def status_subscribe_request(list, component, m_id)
          items = list.map { |item| item.slice('sCI', 'n', 'uRt', 'sOc') }
          request = StatusSubscribe.new('cId' => component, 'sS' => items, 'mId' => m_id || Message.make_m_id)
          apply_nts_message_attributes(request)
          request
        end

        # Build and send a StatusSubscribe. Returns Result<StatusSubscribe>.
        def subscribe_to_status(status_list, component: nil, m_id: nil, validate: true)
          readiness = validate_ready 'subscribe to status'
          return readiness if readiness.failure?

          component ||= main&.c_id
          return missing_component_result unless component

          message = status_subscribe_request(StatusList.new(status_list), component, m_id)
          send_message(message, validate: validate).map(&:message)
        end

        def subscribe_to_status!(...)
          subscribe_to_status(...).value!
        end

        # Build, send a StatusSubscribe and collect the first matching status update. Returns Result<Exchange>.
        def subscribe_to_status_and_collect(status_list, within:, component: nil, m_id: nil, validate: true)
          readiness = validate_ready 'subscribe to status'
          return readiness if readiness.failure?

          component ||= main&.c_id
          return missing_component_result unless component

          list = StatusList.new(status_list)
          message = status_subscribe_request(list, component, m_id)
          collector = StatusCollector.new(self, list.to_a, timeout: within, m_id: message.m_id,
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
          component ||= main&.c_id
          return missing_component_result unless component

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
          send_message(message, validate: validate).map(&:message)
        end

        def write_protocol(message)
          return super unless message.is_a?(StatusSubscribe) || message.is_a?(StatusUnsubscribe)

          change = pending_status_change(message)
          return super unless change

          pending = @pending_status_changes
          id = message.m_id
          pending[id] = change
          delivery = super
        ensure
          settle_status_change(pending.delete(id)) if pending && !delivery&.success? && pending[id].equal?(change)
        end

        def pending_status_change(message)
          wire = JSON.parse(message.json)
          return if @component_list_received && !components.key?(wire['cId'])

          items = wire['sS']
          return unless valid_subscription_items?(items)

          entries = items.to_h { |item| [item.values_at('sCI', 'n'), item] }
          PendingStatusChange.new(wire['cId'], entries, @status_wait_ids.include?(message.m_id))
        end

        def valid_subscription_items?(items)
          items.is_a?(Array) && items.all? { |item| item.is_a?(Hash) && item['sCI'] && item['n'] }
        end

        def take_status_change(id)
          change = @pending_status_changes[id]
          return unless change

          # A later confirmation supersedes only overlapping attributes of earlier requests.
          @pending_status_changes.each_pair do |older_id, older|
            break if older_id == id
            next unless older.component == change.component

            change.items.each_key { |key| older.items.delete(key) }
          end
          @pending_status_changes.delete(id)
        end

        def status_subscribe_acknowledged(original)
          change = take_status_change(original.m_id)
          return if !change || change.items.empty?

          change.items.each_pair do |key, item|
            confirm_subscription_item(change, key, item.slice('uRt', 'sOc'))
          end
          find_component(change.component).allow_repeat_updates(change.items.values)
          settle_status_change(change)
        end

        def confirm_subscription_item(change, key, settings)
          code, name = key
          by_code = (@status_subscriptions[change.component] ||= {})
          (by_code[code] ||= {})[name] = settings
          remember_status_owner(change, key, settings)
        end

        def status_unsubscribe_acknowledged(original)
          change = take_status_change(original.m_id)
          return unless change

          change.items.each_key do |key|
            remove_subscription_item(change.component, *key)
            remember_status_owner(change, key, nil)
          end
          settle_status_change(change)
        end

        def unsubscribe_to_status!(...)
          unsubscribe_to_status(...).value!
        end

        # unsubscribes to all statuses (with all attributes) defined in the used SXL
        def unsubscribe_from_all(component: nil)
          component ||= main&.c_id
          return missing_component_result unless component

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
