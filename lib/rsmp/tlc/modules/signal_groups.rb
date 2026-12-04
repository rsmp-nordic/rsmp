module RSMP
  module TLC
    module Modules
      # Signal groups and signal priority management
      # Handles signal group status and priority requests
      module SignalGroups
        def add_signal_group(group)
          @signal_groups << group
        end

        def update_signal_groups(now)
          previous = format_signal_group_status
          @signal_groups.each(&:timer)
          return if previous == format_signal_group_status

          cycle = current_plan&.cycle_time
          @signal_change_millisecond = cycle && ((now.to_r * 1000).floor % (cycle * 1000))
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

        # M0022 - Signal priority request
        def handle_m0022(arg, _options = {})
          id = arg['requestId']
          type = arg['type']
          priority = validate_priority_request(arg)

          case type
          when 'new'
            create_priority_request(id, arg)
          when 'update'
            log "Updating Priority Request #{id}", level: :info
          when 'cancel'
            priority.cancel
            log "Priority request with id #{id} cancelled.", level: :info
          end
        end

        private

        def validate_priority_request(arg)
          id = arg['requestId']
          priority = @signal_priorities.find { |entry| entry.id == id }
          case arg['type']
          when 'new'
            raise MessageRejected, "Priority Request #{id} already exists" if priority

            node.find_component(arg['signalGroupId']) if arg['signalGroupId']
          when 'update', 'cancel'
            raise MessageRejected, "Cannot #{arg['type']} priority request #{id}, not found" unless priority
          else
            raise MessageRejected, "Unknown type #{arg['type']}"
          end
          priority
        end

        def create_priority_request(id, arg)
          signal_group = node.find_component arg['signalGroupId'] if arg['signalGroupId']
          @signal_priorities << SignalPriority.new(
            node: self,
            id: id,
            level: arg['level'],
            eta: arg['eta'],
            vehicle_type: arg['vehicleType']
          )
          log "Priority request #{id} for signal group #{signal_group.c_id} received.", level: :info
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
