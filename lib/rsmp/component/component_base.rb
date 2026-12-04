module RSMP
  # RSMP component base class.
  class ComponentBase
    attr_reader :c_id, :component_type, :name, :ntsoid, :xnid, :node, :alarms, :statuses,
                :aggregated_status_bools, :grouped

    AGGREGATED_STATUS_KEYS = %i[local_control
                                communication_disruption
                                high_priority_alarm
                                medium_priority_alarm
                                low_priority_alarm
                                normal
                                rest
                                not_connected].freeze

    def initialize(node:, id:, **attributes)
      type = attributes[:type]
      name = attributes[:name]
      ntsoid = attributes[:ntsoid]
      xnid = attributes[:xnid]
      grouped = attributes.fetch(:grouped, false)

      if grouped == false && (ntsoid || xnid)
        raise RSMP::ConfigurationError,
              'ntsoid and xnid are only allowed for grouped objects'
      end

      @c_id = id
      @component_type = type
      @name = name || id
      @ntsoid = ntsoid
      @xnid = xnid
      @node = node
      @grouped = grouped
      clear_aggregated_status
      @alarms = {}
    end

    def inspect
      "#<#{self.class.name}:#{object_id}:#{object_id} c_id:#{@c_id}>"
    end

    def update_metadata(type: nil, name: nil)
      changed = (type && type != @component_type) || (name && name != @name)
      @component_type = type if type
      @name = name if name
      @node.component_list_changed if changed
    end

    def now
      node.now
    end

    def clear_alarm_timestamps
      @alarms.each_value(&:clear_timestamp)
    end

    def get_alarm_state(alarm_code, **defaults)
      @alarms[alarm_code] ||= RSMP::AlarmState.new(component: self, code: alarm_code, **defaults)
    end

    def clear_aggregated_status
      @aggregated_status_bools = AGGREGATED_STATUS_KEYS.map { |key| key == :normal }.freeze
    end

    def aggregated_status
      AGGREGATED_STATUS_KEYS.select.with_index { |_key, index| @aggregated_status_bools[index] }
    end

    def log(str, options)
      default = { component: c_id }
      @node.log str, default.merge(options)
    end

    def set_aggregated_status(status, options = {})
      status = [status] if status.is_a? Symbol
      raise ArgumentError, 'aggregated status must be an Array' unless status.is_a? Array

      status = status.map { |key| key == :communication_distruption ? :communication_disruption : key }
      replace_aggregated_status(AGGREGATED_STATUS_KEYS.map { |key| status.include?(key) }, options)
    end

    def aggregated_status_bools=(status)
      raise ArgumentError, 'aggregated status must be an Array' unless status.is_a? Array
      raise ArgumentError, 'aggregated status must contain 8 elements' unless status.size == 8

      raise ArgumentError, 'aggregated status bits must be boolean' unless status.all? do |bit|
        [true, false].include?(bit)
      end

      replace_aggregated_status(status.dup, {})
    end

    def aggregated_status_changed(options = {})
      @node.aggregated_status_changed self, options
    end

    private

    def replace_aggregated_status(bits, options)
      return if bits == @aggregated_status_bools

      @aggregated_status_bools = bits.freeze
      aggregated_status_changed(options)
    end
  end
end
