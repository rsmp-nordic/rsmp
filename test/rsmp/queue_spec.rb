require_relative '../support/site_proxy_stub'

describe RSMP::Queue do
  let(:collect_timeout) { 0.01 }

  with 'receiving lifecycle' do
    it 'starts receiving, retains early messages, and stops receiving' do
      proxy = RSMP::SiteProxyStub.new Async::Task.current
      queue = subject.new proxy
      queue.start
      first = RSMP::Watchdog.new
      proxy.distribute first
      queue.stop
      proxy.distribute RSMP::Watchdog.new

      expect(queue.wait_for_message!.equal?(first)).to be == true
      expect(queue.messages).to be == []
      expect(proxy.receivers).to be == []
    end
  end

  with '#handle_message' do
    it 'queues message' do
      queue = subject.new nil
      queue.receive RSMP::Watchdog.new
      queue.receive RSMP::StatusUpdate.new
      expect(queue.messages.size).to be == 2
    end
  end

  with '#wait_for_message' do
    it 'returns already queued message' do
      queue = subject.new nil
      queue.receive RSMP::Watchdog.new
      queue.receive RSMP::StatusUpdate.new

      expect(queue.wait_for_message.value).to be_a(RSMP::Watchdog)
      expect(queue.wait_for_message.value).to be_a(RSMP::StatusUpdate)
    end

    it 'returns once messages are received' do
      task = Async::Task.current
      queue = subject.new nil
      wait_task = task.async do
        got = queue.wait_for_message timeout: collect_timeout
        expect(got.success?).to be == true
        expect(got.value).to be_a(RSMP::StatusUpdate)
        expect(queue.messages).to be(:empty?)
      end
      queue.receive RSMP::StatusUpdate.new
      wait_task.wait
    end

    it 'delivers one message to one waiting consumer and times out the other' do
      queue = subject.new nil
      consumers = Array.new(2) { Async { queue.wait_for_message(timeout: collect_timeout) } }
      message = RSMP::Watchdog.new
      queue.receive message

      results = consumers.map(&:wait)
      expect(results.select(&:success?).map(&:value)).to be == [message]
      expect(results.select(&:failure?).map { |result| result.failure.code }).to be == [:timeout]
    end

    it 'keeps remaining consumers waiting for the next arrival without a queue timeout' do
      queue = subject.new nil
      consumers = Array.new(2) { Async { queue.wait_for_message! } }
      first = RSMP::Watchdog.new
      second = RSMP::StatusUpdate.new
      queue.receive first
      Async::Task.current.yield
      queue.receive second

      expect(consumers.to_set(&:wait)).to be == Set[first, second]
    end

    it 'respects filter' do
      queue = subject.new nil, filter: RSMP::Filter.new(type: 'StatusUpdate')
      queue.receive RSMP::Watchdog.new
      queue.receive RSMP::StatusUpdate.new

      expect(queue.wait_for_message.value).to be_a(RSMP::StatusUpdate)
    end

    it 'times out if no message received' do
      queue = subject.new nil
      result = queue.wait_for_message(timeout: collect_timeout)
      expect(result.failure?).to be == true
      expect(result.failure.code).to be == :timeout
      expect(result.failure.message).to be == "No message was received within #{collect_timeout}s"
      expect { queue.wait_for_message!(timeout: collect_timeout) }.to raise_exception(RSMP::OperationError)
    end

    it 'converts an outer timeout when no queue timeout was supplied' do
      queue = subject.new nil
      result = Async::Task.current.with_timeout(collect_timeout) { queue.wait_for_message }
      expect(result.failure?).to be == true
      expect(result.failure.code).to be == :timeout
      expect(result.failure.cause).to be_a(Async::TimeoutError)
      expect(result.failure.message).to be =~ /\ACaller timed out after waiting \d+\.\d+s for a message\z/

      begin
        Async::Task.current.with_timeout(collect_timeout) { queue.wait_for_message! }
      rescue RSMP::OperationError => e
        failure = e.failure
      end
      expect(failure.code).to be == :timeout
      expect(failure.cause).to be_a(Async::TimeoutError)
      expect(failure.message).to be =~ /\ACaller timed out after waiting \d+\.\d+s for a message\z/
    end

    it 'reports the actual wait when the caller times out before the queue' do
      queue = subject.new nil
      result = Async::Task.current.with_timeout(collect_timeout) { queue.wait_for_message(timeout: 60) }

      expect(result.failure.message).to be =~ /\ACaller timed out after waiting \d+\.\d+s for a message\z/
    end
  end
end
