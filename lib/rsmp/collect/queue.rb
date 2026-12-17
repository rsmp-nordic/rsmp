# Top-level RSMP namespace.
module RSMP
  # Receives items from a Distributor and keeps them in a queue.
  # The client can wait for messages and will get them one by one.
  class Queue
    include Receiver

    class WaitTimeout < Async::TimeoutError; end
    private_constant :WaitTimeout

    attr_reader :messages

    # Allow queues to be started by a proxy's collect factory, like collectors.
    alias start start_receiving
    alias stop stop_receiving

    def initialize(distributor, filter: nil)
      initialize_receiver distributor, filter: filter
      @condition = Async::Notification.new
      clear
    end

    def clear
      @messages = []
    end

    def wait_for_message(timeout: nil)
      return Result.success(@messages.shift) unless @messages.empty?

      started = Async::Clock.now
      message = if timeout
                  Async::Task.current.with_timeout(timeout, WaitTimeout) { next_message }
                else
                  next_message
                end
      Result.success(message)
    rescue Async::TimeoutError => e
      reason = if e.is_a?(WaitTimeout)
                 "No message was received within #{timeout}s"
               else
                 elapsed = (Async::Clock.now - started).round(3)
                 "Caller timed out after waiting #{elapsed}s for a message"
               end
      Result.failure(:timeout, message: reason, source: :timeout, cause: e)
    end

    def wait_for_message!(...)
      wait_for_message(...).value!
    end

    def handle_message(message)
      @messages << message
      @condition.signal
    end

    private

    def next_message
      @condition.wait while @messages.empty?
      @messages.shift
    end
  end
end
