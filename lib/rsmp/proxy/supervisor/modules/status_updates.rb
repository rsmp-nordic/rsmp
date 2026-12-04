module RSMP
  class SupervisorProxy < Proxy
    module Modules
      # Periodic and on-change status update handling.
      module StatusUpdates
        StatusSample = Data.define(:item, :subscription)

        def status_signature(item)
          code = item['sCI']
          type, version = status_schema(code)
          descriptor = RSMP::Schema.sxl_argument_descriptor(type, version, :statuses, code, item['n'])
          value = item['s']
          [descriptor ? Message.encode_sxl_value(value, descriptor) : value, item['q']]
        end

        def due_status_sample(component, code, name, subscription, now)
          return if subscription[:sending]
          return measurement_sample(component, code, name, subscription) if subscription[:window_start]

          last = subscription[:last_sent_at]
          periodic = subscription[:interval].positive? && (!last || now - last >= subscription[:interval])
          return unless periodic || subscription[:on_change]

          item = fetch_status_value(component, { 'sCI' => code, 'n' => name }, subscription: true)
          return unless periodic || status_signature(item) != subscription[:last_sent]

          StatusSample.new(item, subscription)
        end

        def measurement_sample(component, code, name, subscription)
          start = subscription.fetch(:window_start)
          finish = start + subscription.fetch(:interval)
          return if clock.now < finish

          value, quality = component.measure_status(code, name, from: start, to: finish)
          item = { 'sCI' => code, 'n' => name, 's' => value, 'q' => quality }
          StatusSample.new(item, subscription)
        end

        def status_update_timer(now)
          return if state == :connected

          component_ids = @status_subscriptions.keys
          component_ids.each do |id|
            by_code = @status_subscriptions[id]
            next unless by_code

            if core_3_3_0_or_newer? && !@site.components.key?(id)
              @status_subscriptions.delete(id)
              next
            end

            component = @site.find_component(id)
            samples = due_component_samples(component, by_code, now)
            deliver_status_samples(id, component, samples, now) unless samples.empty?
          end
        end

        def due_component_samples(component, by_code, now)
          by_code.each_with_object([]) do |(code, by_name), samples|
            probe = StatusUpdate.new('sS' => [{ 'sCI' => code }])
            next if core_3_3_0_or_newer? && !sxl_message_allowed?(probe)

            by_name.each_pair do |name, subscription|
              sample = due_status_sample(component, code, name, subscription, now)
              samples << sample if sample
            end
          end
        end

        def deliver_status_samples(id, component, samples, now)
          with_pending_status_samples(samples) do |subscriptions|
            yield if block_given?
            result = send_status_samples(id, samples)
            return result if result.failure?

            delivered = result.value!.message.attribute('sS')
            record_status_delivery(delivered, subscriptions, now)
            component&.status_items_delivered(delivered, self)
            component&.status_updates_sent if delivered.size == samples.size
            result
          end
        end

        def with_pending_status_samples(samples)
          subscriptions = samples.to_h { |sample| [sample.item.values_at('sCI', 'n'), sample.subscription] }.compact
          subscriptions.each_value { |sub| sub[:sending] = true }
          yield subscriptions
        ensure
          subscriptions&.each_value { |sub| sub.delete(:sending) }
        end

        def send_status_samples(id, samples)
          update = StatusUpdate.new('cId' => id, 'sTs' => clock.to_s, 'sS' => samples.map(&:item))
          apply_nts_message_attributes(update)
          send_generated_message(update)
        end

        def record_status_delivery(items, subscriptions, now)
          items.each do |item|
            sub = subscriptions[item.values_at('sCI', 'n')]
            next unless sub

            sub[:last_sent] = status_signature(item)
            sub[:last_sent_at] = now
            sub[:window_start] += sub[:interval] if sub[:window_start]
          end
        end
      end
    end
  end
end
