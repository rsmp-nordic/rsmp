require_relative '../support/proxy_helper'

describe RSMP::Distributor do
  include ProxyHelper

  let(:proxy) { build_supervisor_proxy(build_site(core_version: '3.2.2'), core_version: '3.2.2') }
  let(:received) { [] }

  def collect_messages
    receiver = Object.new
    messages = received
    receiver.define_singleton_method(:receive) { |message| messages << message }
    receiver.define_singleton_method(:receive_event) { |_event| nil }
    proxy.add_receiver(receiver)
  end

  it 'delivers an independent send while a received packet is awaiting processing' do
    collect_messages
    resume = Async::Promise.new
    proxy.define_singleton_method(:process_message) do |_message|
      resume.wait
      raise RSMP::MessageRejected, 'rejected by handler'
    end
    incoming = RSMP::MessageAck.new('oMId' => RSMP::Message.make_m_id)
    reader = Async { proxy.process_packet(incoming.attributes.to_json) }
    sent = RSMP::Watchdog.new('wTs' => proxy.clock.to_s)
    expect(proxy.send_message!(sent).sent?).to be == true
    expect(received).to be == [sent]
    resume.resolve(true)
    expect(reader.wait.failure?).to be == true
    expect(received).to be(:include?, sent)
    expect(received.map(&:type)).not.to be(:include?, 'MessageAck')
  ensure
    reader&.stop
  end

  it 'publishes successful nested batches in order when the outer operation succeeds' do
    collect_messages
    proxy.with_deferred_distribution do
      proxy.distribute(:first)
      proxy.with_deferred_distribution { proxy.distribute(:second) }
      expect do
        proxy.with_deferred_distribution do
          proxy.distribute(:discarded)
          raise ArgumentError
        end
      end.to raise_exception(ArgumentError)
      proxy.distribute(:third)
      expect(received).to be == []
    end
    expect(received).to be == %i[first second third]
  end

  it 'discards nested messages when an outer batch is cancelled' do
    collect_messages
    task = Async do
      proxy.with_deferred_distribution do
        proxy.with_deferred_distribution { proxy.distribute(:cancelled) }
        Async::Promise.new.wait
      end
    end
    task.stop
    proxy.distribute(:next)
    expect(received).to be == [:next]
  end
end
