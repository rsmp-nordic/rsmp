module RSMP
  # A proxy to a remote RSMP component.
  class ComponentProxy < ComponentBase
    def initialize(node:, id:, **attributes)
      super
      @alarms = {}
      @statuses = {}
      @status_timestamps = {}
      @allow_repeat_updates = {}
    end

    # allow the next status update to be a repeat value
    def allow_repeat_updates(subscribe_list)
      subscribe_list.each do |item|
        sci = item['sCI']
        n = item['n']
        @allow_repeat_updates[sci] ||= Set.new # Set is like an array, but with no duplicates
        @allow_repeat_updates[sci] << n
      end
    end

    # Check live values only for known change-only subscriptions. Buffered
    # values may have been generated under different subscription settings.
    def check_repeat_values(message, subscription_list)
      timestamp = message.wire_timestamp('sTs')
      message.attribute('sS').each do |item|
        next if historical_status_item?(item, timestamp)

        check_status_item_for_repeats(item, subscription_list)
      end
    end

    def check_status_item_for_repeats(item, subscription_list)
      return if item['q'] == 'old'

      status_code = item['sCI']
      status_name = item['n']
      return if update_rate_set?(subscription_list, status_code, status_name)
      return unless should_check_repeats?(subscription_list, status_code, status_name)

      new_values = { 's' => item['s'], 'q' => item['q'] }
      old_values = @statuses.dig(status_code, status_name)
      raise RSMP::RepeatedStatusError, "no change for #{status_code} '#{status_name}'" if new_values == old_values
    end

    def update_rate_set?(subscription_list, status_code, status_name)
      urt = subscription_list.dig(c_id, status_code, status_name, 'uRt')
      urt.to_f.positive?
    end

    def should_check_repeats?(subscription_list, status_code, status_name)
      subscription = subscription_list.dig(c_id, status_code, status_name)
      return false unless subscription
      return false if subscription['sOc'] == false
      return false if @allow_repeat_updates[status_code]&.include?(status_name)

      true
    end

    def historical_status_item?(item, timestamp)
      code, name = item.values_at('sCI', 'n')
      previous = @status_timestamps[[code, name]]
      return false unless previous

      timestamp < previous || (timestamp == previous && item['q'] == 'old' && @statuses.dig(code, name, 'q') != 'old')
    end

    def store_status(message)
      timestamp = message.wire_timestamp('sTs')
      message.attribute('sS').each do |item|
        next if historical_status_item?(item, timestamp)

        code, name = item.values_at('sCI', 'n')
        (@statuses[code] ||= {})[name] = item.slice('s', 'q')
        @status_timestamps[[code, name]] = timestamp
        @allow_repeat_updates[code]&.delete(name) unless item['q'] == 'old'
      end
    end

    def store_aggregated_status(bits, timestamp)
      return if @aggregate_timestamp && timestamp < @aggregate_timestamp

      @aggregate_timestamp = timestamp
      self.aggregated_status_bools = bits
    end

    # handle incoming alarm
    def handle_alarm(message)
      code = message.attribute('aCId')
      alarm = get_alarm_state code
      alarm.update_from_message(message, allow_history: true)
    end
  end
end
