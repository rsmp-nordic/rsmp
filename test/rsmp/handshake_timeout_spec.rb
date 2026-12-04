require_relative '../support/proxy_helper'

describe 'Handshake deadlines' do
  include ProxyHelper

  def next_event(node, type)
    promise = Async::Promise.new
    receiver = Object.new
    receiver.define_singleton_method(:receive_event) { |event| promise.resolve(event) if event.type == type }
    node.add_event_receiver(receiver)
    promise
  end

  it 'releases an incoming connection that never completes its first frame' do
    supervisor = RSMP::Supervisor.new(supervisor_settings: { 'default' => { 'timeouts' => { 'ready' => 0.03 } } },
                                      log_settings: { 'active' => false })
    rejected = next_event(supervisor, :connection_rejected)
    TCPServer.open('127.0.0.1', 0) do |server|
      TCPSocket.open('127.0.0.1', server.local_address.ip_port) do |client|
        client.write('{"mType"')
        handler = Async { supervisor.handle_connection(server.accept) }
        event = rejected.wait(timeout: 1)
        expect(event.failure.code).to be == :handshake_timeout
        expect(event.failure.source).to be == :timeout
        expect(client.read).to be == ''
        expect(supervisor.proxies).to be == []
      ensure
        handler&.stop
      end
    end
  end

  it 'counts time spent reading the first frame against the identified site deadline' do
    supervisor = RSMP::Supervisor.new(log_settings: { 'active' => false })
    ended = next_event(supervisor, :connection_ended)
    local, remote = Socket.pair(:UNIX, :STREAM)
    stream = IO::Stream::Buffered.new(local)
    proxy = RSMP::SiteProxy.new(
      supervisor: supervisor, ip: '127.0.0.1', port: 12_345, socket: local, stream: stream,
      protocol: RSMP::Protocol.new(stream), site_id: 'TLC001', info: { accepted_at: Async::Clock.now - 10 },
      site_settings: RSMP::Config.merge(supervisor.supervisor_settings['default'], 'timeouts' => { 'ready' => 5 })
    )
    proxy.setup_site_settings
    proxy.start
    expect(ended.wait(timeout: 1).failure.code).to be == :handshake_timeout
    expect(proxy.disconnected?).to be == true
  ensure
    proxy&.stop
    remote&.close
    local&.close
  end

  [false, true].each do |acknowledge|
    it "closes a site session without a Version response (Version acknowledged: #{acknowledge})" do
      site = build_site(core_version: '3.3.0', 'timeouts' => { 'ready' => 0.05 })
      ended = next_event(site, :connection_ended)
      local, remote = Socket.pair(:UNIX, :STREAM)
      stream = IO::Stream::Buffered.new(local)
      peer = RSMP::Protocol.new(IO::Stream::Buffered.new(remote))
      proxy = RSMP::SupervisorProxy.new(site: site, ip: '127.0.0.1', port: 12_345, socket: local,
                                        stream: stream, protocol: RSMP::Protocol.new(stream))
      proxy.start
      request = JSON.parse(peer.read_line)
      expect(request['type']).to be == 'Version'
      peer.write_lines(RSMP::MessageAck.new('oMId' => request['mId']).generate_json) if acknowledge

      event = ended.wait(timeout: 1)
      expect(event.failure.code).to be == :handshake_timeout
      expect(event.context[:reason]).to be == :handshake_timeout
      expect(proxy.disconnected?).to be == true
      proxy.wait
    ensure
      proxy&.stop
      remote&.close
      local&.close
    end
  end
end
