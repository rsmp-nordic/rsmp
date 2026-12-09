module RSMP
  # Tracks the components reported by a remote site.
  module SiteComponentInventory
    def process_component_list(message)
      log "Received #{message.type}", message: message, level: :log
      rebuild_components_from_list(message.attribute('components'))
      @component_list_received = true
      @status_subscriptions.keep_if { |id, _| @components.key?(id) }
      @pending_status_changes.keep_if { |_, change| @components.key?(change.component) }
      acknowledge message
    end

    def rebuild_components_from_list(items)
      check_component_list_ids(items)
      main_id = @site_settings.dig('components', 'main')&.keys&.first
      previous = @components
      @components = {}
      @main = nil
      items.each do |item|
        grouped = item['id'] == main_id
        component = listed_component(item, previous[item['id']], grouped)
        @components[component.c_id] = component
        @main = component if grouped
      end
    end

    def check_component_list_ids(items)
      ids = items.map { |item| item['id'] }
      raise MessageRejected, 'Duplicate component IDs' unless ids.uniq == ids

      return if ids == ids.sort_by { |id| natural_sort_key(id) }

      log 'ComponentList IDs are outside natural order', level: :warning
    end

    def listed_component(item, previous, grouped)
      if previous && previous.component_type == item['type']
        previous.update_metadata(name: item['name'] || item['id'])
        return previous
      end

      ComponentProxy.new(id: item['id'], node: self, type: item['type'], name: item['name'], grouped: grouped)
    end

    def build_component(id:, type:, settings: {})
      settings ||= {}
      if type == 'main'
        ComponentProxy.new id: id, node: self, type: type, name: settings['name'], grouped: true,
                           ntsoid: settings['ntsOId'], xnid: settings['xNId']
      else
        ComponentProxy.new id: id, node: self, type: type, name: settings['name'], grouped: false
      end
    end

    def infer_component_type(component_id)
      raise UnknownComponent, "Component #{component_id} is absent from the ComponentList" if @component_list_received

      ComponentProxy
    end

    private

    def component_for_response(message, list, undefined_fields)
      id = message.attribute('cId')
      if @component_list_received && !@components.key?(id)
        items = message.attribute(list)
        return if undefined_response_items?(items, undefined_fields)
      end

      find_component(id)
    end

    def undefined_response_items?(items, fields)
      return false unless items.is_a?(Array) && !items.empty?

      items.all? { |item| item.is_a?(Hash) && item >= fields }
    end
  end
end
