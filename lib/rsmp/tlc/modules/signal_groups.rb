module RSMP
  module TLC
    module Modules
      # Signal groups and signal priority management
      # Handles signal group status and priority requests
      module SignalGroups
        REFERENCE_FIELDS = %w[signalGroupId inputId connectionId approachId laneInId laneOutId priorityId].freeze

        def add_signal_group(group)
          @signal_groups << group
        end

        def update_signal_groups(now)
          previous = format_signal_group_status
          @signal_groups.each(&:timer)
          return if previous == format_signal_group_status

          @signal_change_millisecond = current_plan&.cycle_millisecond(now)
        end

        def signal_priority_changed(priority, state); end

        # remove all stale priority requests
        def prune_priorities
          @signal_priorities.delete_if(&:prune?)
        end

        def priority_list
          @signal_priorities.map do |priority|
            {
              'r' => priority.id,
              't' => RSMP::Clock.to_s(priority.updated),
              's' => priority.state
            }
          end
        end

        def find_priority(id)
          @signal_priorities.find { |entry| entry.id == id }
        end

        # M0022 - Signal priority request
        def handle_m0022(arg, _options = {})
          id = arg['requestId']
          type = arg['type']
          priority = validate_priority_request(arg)

          case type
          when 'new'
            create_priority_request(id, arg)
          when 'update'
            priority.update(**arg.slice('level', 'eta').transform_keys(&:to_sym))
            log "Updating Priority Request #{id}", level: :info
          when 'cancel'
            priority.cancel
            log "Priority request with id #{id} cancelled.", level: :info
          end
        end

        private

        def validate_priority_request(arg)
          id = arg['requestId']
          priority = find_priority(id)
          case arg['type']
          when 'new'
            raise MessageRejected, "Priority Request #{id} already exists" if priority

            validate_priority_reference(arg)
          when 'update', 'cancel'
            raise MessageRejected, "Cannot #{arg['type']} priority request #{id}, not found" unless priority
            raise MessageRejected, "Priority request #{id} has ended" if priority.prune?

            allowed = %w[type requestId]
            allowed += %w[eta level] if arg['type'] == 'update'
            raise MessageRejected, "Unexpected #{arg['type']} arguments" unless (arg.keys - allowed).empty?
          else
            raise MessageRejected, "Unknown type #{arg['type']}"
          end
          priority
        end

        def validate_priority_reference(arg)
          targets = arg.slice(*REFERENCE_FIELDS).except('laneOutId', 'priorityId')
          unless targets.one? || (targets.empty? && arg.key?('priorityId'))
            raise MessageRejected, 'Specify one movement for the priority request'
          end
          raise MessageRejected, 'laneOutId requires laneInId' if arg.key?('laneOutId') && !arg.key?('laneInId')

          validate_local_priority_target(arg)
        end

        def validate_local_priority_target(arg)
          group_id = arg['signalGroupId']
          if group_id && @signal_groups.none? { |group| group.c_id == group_id }
            raise MessageRejected, "Unknown signal group #{group_id}"
          end

          input = arg['inputId']
          raise MessageRejected, "Unknown priority input #{input}" if input && !input.to_i.between?(1, @inputs.size)
        end

        def create_priority_request(id, arg)
          @signal_priorities << SignalPriority.new(
            node: self,
            id: id,
            level: arg['level'],
            eta: arg['eta'],
            vehicle_type: arg['vehicleType'],
            reference: arg.slice(*REFERENCE_FIELDS)
          )
          log "Priority request #{id} received", level: :info
        end

        # S0001 - Signal group status
        def handle_s0001(_status_code, status_name = nil, _options = {})
          case status_name
          when 'signalgroupstatus'
            TrafficControllerSite.make_status format_signal_group_status
          when 'cyclecounter', 'basecyclecounter'
            TrafficControllerSite.make_status @cycle_counter.to_s
          when 'millisecond'
            return [nil, 'unknown'] unless @signal_change_millisecond&.between?(0, 999_999)

            TrafficControllerSite.make_status @signal_change_millisecond
          when 'stage'
            TrafficControllerSite.make_status 0.to_s
          end
        end

        # S0017 - Number of signal groups
        def handle_s0017(_status_code, status_name = nil, _options = {})
          case status_name
          when 'number'
            TrafficControllerSite.make_status @signal_groups.size
          end
        end

        # S0033 - Signal priority status
        def handle_s0033(_status_code, status_name = nil, _options = {})
          case status_name
          when 'status'
            TrafficControllerSite.make_status priority_list
          end
        end
      end
    end
  end
end
