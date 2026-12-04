module RSMP
  class SupervisorProxy < Proxy
    module Modules
      # Status request and subscription handling
      module Status
        include StatusUpdates

        def rsmpify_value(value, quality)
          if %w[undefined unknown].include?(quality.to_s)
            nil
          else
            value
          end
        end

        def fetch_status_values(component, args, subscription: false)
          args.map do |arg|
            fetch_status_value(component, arg, subscription: subscription)
          end
        end

        def fetch_status_value(component, arg, subscription: false)
          value, quality = read_component_status(component, arg['sCI'], arg['n'])
          value = component.subscription_value(arg['sCI'], arg['n'], value, self) if subscription
          { 's' => rsmpify_value(value, quality), 'q' => quality.to_s }.merge arg
        rescue UnknownStatus => e
          log e.to_s, level: :warning
          { 's' => nil, 'q' => 'unknown' }.merge arg
        end

        def read_component_status(component, code, name)
          reader = component.method(:get_status)
          case reader.parameters.map(&:first) - [:block]
          in [(:req | :opt), (:req | :opt)]
            reader.call(code, name)
          else
            reader.call(code, name, sxl_version: status_schema(code).last)
          end
        end

        def status_schema(code)
          probe = { 'type' => 'StatusUpdate', 'sS' => [{ 'sCI' => code }] }
          RSMP::Schema.resolve_sxl(probe, schemas: schemas)
        end

        def build_undefined_statuses(args)
          args.map { |arg| arg.dup.merge('q' => 'undefined', 's' => nil) }
        end

        def process_status_request(message, options = {})
          component_id = message.attributes['cId']
          args = message.attributes['sS']

          begin
            component = @site.find_component component_id
            ss = fetch_status_values(component, args)
            log "Received #{message.type}", message: message, level: :log
          rescue UnknownComponent
            log "Received #{message.type} with unknown component id '#{component_id}' and cannot infer type",
                message: message, level: :warning
            ss = build_undefined_statuses(args)
          end

          response = StatusResponse.new({
                                          'cId' => component_id,
                                          'sTs' => clock.to_s,
                                          'sS' => ss,
                                          'mId' => options[:m_id]
                                        })

          apply_nts_message_attributes response
          acknowledge message
          send_generated_message response
        end

        def process_status_subscribe(message)
          log "Received #{message.type}", message: message, level: :log
          modern = core_3_3_0_or_newer?
          validate_core_3_3_subscription!(message) if modern
          id = message.attributes['cId']
          component = @site.find_component(id, build: !modern)
          samples = initial_status_samples(component, id, message.attributes['sS'])
          return acknowledge(message) if samples.empty?

          deliver_status_samples(id, component, samples, Async::Clock.now) { acknowledge(message) }
        end

        alias process_status_subcribe process_status_subscribe

        def initial_status_samples(component, id, items)
          measurements, args = items.partition { |item| component&.measurement_status?(item['sCI']) }
          values = component ? fetch_status_values(component, args, subscription: true) : build_undefined_statuses(args)
          subscriptions = @status_subscriptions.fetch(id, {}).transform_values(&:dup)
          started_at = clock.now
          measurements.each { |item| subscribe_measurement(subscriptions, item, started_at) }
          samples = values.map { |value| subscribe_status_item(subscriptions, value, core_3_3_0_or_newer?) }
          store_status_subscriptions(id, subscriptions)
          samples
        end

        def store_status_subscriptions(id, subscriptions)
          if subscriptions.empty?
            @status_subscriptions.delete(id)
          else
            @status_subscriptions[id] = subscriptions
          end
        end

        def subscribe_measurement(subscriptions, item, started_at)
          interval = Rational(item['uRt'], exception: false)
          raise MessageRejected, 'Measurement interval must be positive' unless interval&.positive?

          names = (subscriptions[item['sCI']] ||= {})
          return if names.dig(item['n'], :interval) == interval

          start = (started_at.to_r / interval).ceil * interval
          names[item['n']] = { interval: interval, window_start: Time.at(start).utc }
        end

        def subscribe_status_item(subs, value, modern)
          if modern && %w[unknown undefined].include?(value['q'])
            remove_status_subscription(subs, value)
          else
            interval = value['uRt'].to_f
            on_change = use_soc? ? value['sOc'] : interval.zero?
            subscription = { interval: interval, on_change: on_change }
            (subs[value['sCI']] ||= {})[value['n']] = subscription
          end
          StatusSample.new(value.except('uRt', 'sOc'), subscription)
        end

        def validate_core_3_3_subscription!(message)
          invalid = message.attributes['sS'].any? do |arg|
            interval = arg['uRt'].to_f
            interval.negative? || (interval.zero? && !arg['sOc'])
          end
          return unless invalid

          raise MessageRejected, 'Subscription interval must be nonnegative and enable interval or sendOnChange'
        end

        def get_status_subscribe_interval(component_id, sci, name)
          @status_subscriptions.dig component_id, sci, name
        end

        def remove_status_subscription(subs, arg)
          sci = arg['sCI']
          return unless subs[sci]

          subs[sci].delete arg['n']
          subs.delete(sci) if subs[sci].empty?
        end

        def process_status_unsubscribe(message)
          log "Received #{message.type}", message: message, level: :log
          component = message.attributes['cId']

          subs = @status_subscriptions[component]
          if subs
            message.attributes['sS'].each { |arg| remove_status_subscription(subs, arg) }
            @status_subscriptions.delete(component) if subs.empty?
          end
          acknowledge message
        end

        alias process_status_unsubcribe process_status_unsubscribe

        def prune_unbuffered_status_subscriptions
          @status_subscriptions.each_key.to_a.each do |component_id|
            by_code = @status_subscriptions[component_id]
            by_code.each_key.to_a.each do |code|
              by_name = by_code[code]
              by_name.delete_if do |name, _subscription|
                status = { 'sCI' => code, 'n' => name }
                !status_buffer_selector?(component_id, status)
              end
              by_code.delete(code) if by_name.empty?
            end
            @status_subscriptions.delete(component_id) if by_code.empty?
          end
        end
      end
    end
  end
end
