module RSMP
  module TLC
    # Weekly assignments and local-time switching points from M0016 and M0017.
    class PlanSchedule
      def initialize(plans)
        @plans = plans
        @week = {}
        @switches = {}
        @events = []
      end

      def assign_days(entries)
        @week.merge!(entries)
        rebuild_events
      end

      def assign_switches(entries)
        @switches.merge!(entries)
        rebuild_events
      end

      def week_status
        @week.sort.map { |day, table| "#{day}-#{table}" }.join(',')
      end

      def switch_status
        @switches.sort.map { |(table, hour, minute), plan| "#{table}-#{plan}-#{hour}-#{minute}" }.join(',')
      end

      def switch_entries(items)
        items.each_with_object({}) do |item, entries|
          match = /\A(\d{1,2})-(\d{1,2})-(\d{1,2})-(\d{1,2})\z/.match(item)
          raise InvalidMessage, "Invalid time table entry #{item}" unless match

          table, plan, hour, minute = match.captures.map(&:to_i)
          validate_switch(table, plan, hour, minute)
          key = [table, hour, minute]
          raise InvalidMessage, "Duplicate switching time #{item}" if entries.key?(key)

          entries[key] = plan
        end
      end

      def plan_at(time)
        return if @events.empty?

        local = time.getlocal
        weekday = (local.wday - 1) % 7
        current = (weekday * 1440) + (local.hour * 60) + local.min
        next_index = @events.bsearch_index { |minute, _plan| minute > current }
        @events[(next_index || 0) - 1].last
      end

      private

      def rebuild_events
        @events = @week.flat_map do |day, table|
          @switches.filter_map do |(number, hour, minute), plan|
            [(day * 1440) + (hour * 60) + minute, plan] if number == table
          end
        end.sort
      end

      def validate_switch(table, plan, hour, minute)
        raise InvalidMessage, "Invalid time table #{table}" unless table.between?(1, 12)
        unless hour.between?(0, 23) && minute.between?(0, 59)
          raise InvalidMessage, "Invalid switch time #{hour}:#{minute}"
        end
        return if plan.zero? || (plan.between?(1, 16) && @plans.key?(plan))

        raise InvalidMessage, "Invalid scheduled plan #{plan}"
      end
    end
  end
end
