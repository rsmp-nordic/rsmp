module RSMP
  class SiteProxy < Proxy
    module Modules
      # Temporary observers share a wire subscription for each component, code and attribute.
      module StatusWaits
        StatusWait = Struct.new(:settings, :owners, :persistent)

        def wait_for_subscribed_status(items, component:, within:)
          id = Message.make_m_id
          owners = @status_waits
          keys = []
          list = items.map do |item|
            key = [component, *item.values_at('sCI', 'n')]
            wait = owners[key] ||= status_wait_for(key, item)
            wait.owners.add(id)
            keys << key
            item.except('uRt', 'sOc').merge(wait.settings)
          end
          @status_wait_ids.add(id)
          subscribe_to_status_and_collect(list, component: component, within: within, m_id: id)
        ensure
          @status_wait_ids.delete(id)
          release_status_wait(owners, keys, id, component) if @status_waits.equal?(owners)
        end

        private

        def remember_status_owner(change, key, settings)
          wait = @status_waits[[change.component, *key]]
          return unless wait && !change.temporary

          wait.persistent = !settings.nil?
          wait.settings = settings if settings
        end

        def settle_status_change(change)
          return unless change && !change.temporary

          keys = change.items.keys.map { |key| [change.component, *key] }
          settle_status_waits(keys, change.component)
        end

        def status_wait_for(key, item)
          component, code, name = key
          active = @status_subscriptions.dig(component, code, name)
          @pending_status_changes.each_value do |change|
            next unless change.component == component && !change.temporary

            pending = change.items[[code, name]]
            active = pending.key?('uRt') ? pending.slice('uRt', 'sOc') : nil if pending
          end
          StatusWait.new(active || item.slice('uRt', 'sOc'), Set.new, !active.nil?)
        end

        def release_status_wait(owners, keys, id, component)
          keys.uniq.each { |key| owners.fetch(key).owners.delete(id) }
          settle_status_waits(keys.uniq, component)
        end

        def settle_status_waits(keys, component)
          remove = keys.filter_map do |key|
            wait = @status_waits[key]
            next unless wait && wait.owners.empty?
            next if pending_status_owner?(component, key.drop(1))

            @status_waits.delete(key)
            { 'sCI' => key[1], 'n' => key[2] } unless wait.persistent
          end
          unsubscribe_to_status(remove, component: component) unless remove.empty?
        end

        def pending_status_owner?(component, key)
          @pending_status_changes.each_value.any? do |change|
            !change.temporary && change.component == component && change.items.key?(key)
          end
        end
      end
    end
  end
end
