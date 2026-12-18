module RSMP
  # Base class for sites and supervisors.
  class Node
    include Logging
    include Task
    include EventSource

    attr_reader :archive, :logger, :task, :clock, :collector

    def initialize(options = {})
      initialize_logging options
      initialize_task
      initialize_event_source
      @clock = Clock.new
      @listen_endpoint = options[:listen_endpoint]
      @collect = options[:collect]
      @traffic_observer = options[:traffic_observer]
    end

    # All connections of this node share its optional frame observer.
    def build_protocol(stream)
      Protocol.new(stream, traffic_observer: @traffic_observer, **(@framing_options || {}))
    end

    def inspect
      "#<#{self.class.name}:#{object_id} id: #{site_id}}>"
    end

    def now
      clock.now
    end

    # stop proxies, then call super
    def stop_subtasks
      @proxies.each(&:stop)
      @proxies.clear
      super
    end

    def check_required_settings(settings, required)
      raise ArgumentError, 'Settings is empty' unless settings

      required.each do |setting|
        raise ArgumentError, "Missing setting: #{setting}" unless settings.include? setting.to_s
      end
    end

    def author
      site_id
    end
  end
end
