module RSMP
  # Things shared between sites and site proxies
  module Components
    attr_reader :components, :main

    def initialize_components
      @components = {}
      @main = nil
    end

    def aggregated_status_changed(component, options = {}); end

    def setup_components(settings)
      return unless settings

      check_component_ids(settings)
      check_main_component settings unless core_3_3_components?
      settings.each_pair do |type, components_by_type|
        next unless components_by_type

        components_by_type.each_pair do |id, component_settings|
          component_settings ||= {}
          component = build_component(id: id, type: type, settings: component_settings)
          component.update_metadata(
            type: component_settings['type'] || type,
            name: component_settings['name'] || id
          )
          @components[id] = component
          @main = @components[id] if type == 'main'
        end
      end
    end

    def core_3_3_components?
      @site_settings && @site_settings['core_version'] == '3.3.0'
    end

    def check_component_ids(settings)
      ids = settings.values.compact.flat_map(&:keys)
      duplicates = ids.tally.select { |_id, count| count > 1 }.keys
      raise ConfigurationError, "Duplicate component IDs: #{duplicates.join(', ')}" unless duplicates.empty?
    end

    def check_main_component(settings)
      raise ConfigurationError, 'main component must be defined' unless settings['main'] && settings['main'].size >= 1
      return unless settings['main'].size > 1

      raise ConfigurationError, "only one main component can be defined, found #{settings['main'].keys.join(', ')}"
    end

    def add_component(component)
      @components[component.c_id] = component
      component_list_changed
      component
    end

    def component_list_changed; end

    def remove_component(id)
      raise ConfigurationError, 'Cannot remove the legacy main component' if @main&.c_id == id &&
                                                                             @site_settings['core_version'] != '3.3.0'

      if core_3_3_components? && @components.size == 1 && @components.key?(id)
        raise ConfigurationError, 'Core 3.3 ComponentList must not be empty'
      end

      removed = @components.delete(id)
      @main = nil if removed == @main
      component_list_changed if removed
      removed
    end

    def natural_sort_key(value)
      value.to_s.split(/(\d+)/).map do |part|
        part.match?(/\A\d+\z/) ? [0, part.to_i, part.length] : [1, part]
      end
    end

    def component_list
      @components.values.sort_by { |component| natural_sort_key(component.c_id) }.map do |component|
        {
          'id' => component.c_id,
          'type' => component.component_type || 'component',
          'name' => component.name || component.c_id
        }
      end
    end

    def infer_component_type(component_id)
      raise UnknownComponent, "Component #{component_id} mising and cannot infer type"
    end

    def find_component(component_id, build: true)
      component = @components[component_id]
      return component if component

      return unless build

      inferred_type = infer_component_type component_id
      component = inferred_type.new node: self, id: component_id
      @components[component_id] = component
      class_name = component.class.name.split('::').last
      class_name << ' component' unless %w[Component ComponentProxy].include?(class_name)
      log "Added component #{component_id} with the inferred type #{class_name}", level: :debug
      component
    end

    def clear_alarm_timestamps
      @components.each_value(&:clear_alarm_timestamps)
    end
  end
end
