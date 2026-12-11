module RSMP
  module TLC
    # Representation of a priority request for a TLC signal.
    class SignalPriority
      attr_reader :state, :node, :id, :level, :eta, :vehicle_type, :age, :updated, :reference

      def initialize(node:, id:, reference: {}, **details)
        @node = node
        @id = id
        @level = details[:level]
        @eta = details[:eta]
        @vehicle_type = details[:vehicle_type]
        @reference = reference.dup.freeze
        self.state = 'received'
      end

      def update(level: @level, eta: @eta)
        @level = level
        @eta = eta
      end

      def prune?
        @state == 'stale' || @state == 'completed'
      end

      def terminal_report?(report)
        prune? && @state == report['s'] && Clock.to_s(@updated) == report['t']
      end

      def cancel
        return unless @state == 'activated'

        self.state = 'completed'
      end

      def state=(state)
        @state = state
        @updated = node.clock.now
        @node.signal_priority_changed self, @state
      end

      def timer
        @age = @node.clock.now - @updated
        case @state
        when 'received'
          if @age >= 0.5
            @node.log "Priority request #{@id} activated.", level: :info
            self.state = 'activated'
          end
        when 'activated'
          if @age >= 1
            @node.log "Priority request #{@id} became stale.", level: :info
            self.state = 'stale'
          end
        end
      end
    end
  end
end
