require_relative '../support/proxy_helper'

describe 'Session cleanup' do
  include ProxyHelper

  %i[stream observer].each do |fault|
    it "finishes disconnecting when the #{fault} raises during cleanup" do
      site = build_site(core_version: '3.2.2')
      input, output = IO.pipe
      reader = Async { Async::Promise.new.wait }
      timer = Async { Async::Promise.new.wait }
      stream = Object.new
      stream.define_singleton_method(:close) { raise IOError, 'stream close failed' if fault == :stream }
      peer = build_supervisor_proxy(site, core_version: '3.2.2', socket: input, stream: stream,
                                          session_closed: false, reader: reader, timer: timer)
      events = []
      receiver = Object.new
      receiver.define_singleton_method(:receive_event) do |event|
        events << event
        raise IOError, 'observer failed' if fault == :observer
      end
      site.add_event_receiver(receiver)
      expect { peer.disconnect! }.to raise_exception(IOError, message: be =~ /#{fault}/)
      expect(input.closed?).to be == true
      expect(reader.cancelled?).to be == true
      expect(timer.cancelled?).to be == true
      expect(peer.disconnected?).to be == true
      peer.disconnect!
      expect(events.map(&:type)).to be == [:connection_ended]
      expect(events.first.context[:reason]).to be == :local_stop
    ensure
      reader&.stop
      timer&.stop
      input&.close
      output&.close
    end
  end
end
