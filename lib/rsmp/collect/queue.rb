# Top-level RSMP namespace.
module RSMP
  # Receives items from a Distributor and keeps them in a queue.
  # The client can wait for messages and will get them one by one.
  class Queue
    include Receiver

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
      message = if timeout && @messages.empty?
                  Async::Task.current.with_timeout(timeout) { next_message }
                else
                  next_message
                end
      Result.success(message)
    rescue Async::TimeoutError => e
      Result.failure(
        :timeout,
        message: "No message was received within #{timeout}s",
        source: :timeout,
        cause: e
      )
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
