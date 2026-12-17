module RSMP
  # Class which distributes messages to receivers
  module Distributor
    attr_reader :receivers

    def inspect
      "#<#{self.class.name}:#{object_id}}>"
    end

    def initialize_distributor
      @receivers = []
      @distribution_batches = {}
    end

    def with_deferred_distribution
      fiber = Fiber.current
      parent = @distribution_batches[fiber]
      batch = @distribution_batches[fiber] = []
      yield
      if parent
        parent.concat(batch)
      else
        batch.each { |message| distribute_immediately(message) }
      end
    ensure
      if parent
        @distribution_batches[fiber] = parent
      else
        @distribution_batches.delete(fiber)
      end
    end

    def add_receiver(receiver)
      raise ArgumentError unless receiver

      @receivers << receiver unless @receivers.include? receiver
    end

    def remove_receiver(receiver)
      raise ArgumentError unless receiver

      @receivers.delete receiver
    end

    def distribute(message)
      raise ArgumentError unless message

      if (batch = @distribution_batches[Fiber.current])
        batch << message
      else
        distribute_immediately message
      end
    end

    def distribute_immediately(message)
      @receivers.dup.each { |receiver| deliver(receiver, :receive, message) }
    end

    def distribute_event(event)
      raise ArgumentError, 'event must be an RSMP::Event' unless event.is_a?(RSMP::Event)

      @receivers.dup.each { |receiver| deliver(receiver, :receive_event, event) }
    end

    private

    def deliver(receiver, method, value)
      receiver.public_send(method, value)
    rescue StandardError => e
      remove_receiver(receiver)
      raise unless receiver.respond_to?(:crash)

      receiver.crash(e)
    end
  end
end
