require_relative '../support/listener_helper'
describe RSMP::Supervisor do
  include ListenerHelper

  it 'binds the configured listener address' do
    bound = Async::Promise.new
    wrapper = IO::Endpoint::Wrapper.new
    accept = wrapper.method(:accept)
    mock(wrapper).replace(:accept) do |socket, **options, &handler|
      bound.resolve(socket.local_address)
      accept.call(socket, **options, &handler)
    end
    mock(IO::Endpoint::Wrapper).replace(:default) { wrapper }
    supervisor = RSMP::Supervisor.new(supervisor_settings: { 'ip' => '127.0.0.1', 'port' => 0 },
                                      log_settings: { 'active' => false })
    supervisor.start
    address = bound.wait(timeout: 1)
    expect(address.ip_address).to be == '127.0.0.1'
    expect(address.ip_port).to be > 0
  ensure
    supervisor&.stop
  end

  it 'reports an occupied port before waiting for a site and can restart on the released port' do
    port = listener_port
    supervisor = RSMP::Supervisor.new(supervisor_settings: { 'ip' => '127.0.0.1', 'port' => port },
                                      log_settings: { 'active' => false })
    supervisor.start
    failure = supervisor.wait_for_startup(timeout: 2).failure
    expect(failure.code).to be == :listen_failed
    expect(failure.cause).to be_a(Errno::EADDRINUSE)
    expect(failure.message).to be == "Cannot start supervisor on 127.0.0.1:#{port}. Address already in use."
    expect(supervisor.wait.failure).to be == failure

    listener.close
    supervisor.start
    expect(supervisor.wait_for_startup(timeout: 2)).to be(:success?)
    socket = IO::Endpoint.tcp('127.0.0.1', port).connect
    expect(supervisor.wait_for_startup(timeout: 2)).to be(:success?)
  ensure
    socket&.close
    supervisor&.stop
  end

  it 'waits for the listener to finish binding' do
    gate = Async::Promise.new
    mock(listener).before(:accept) { gate.wait }
    supervisor = start_socket_supervisor
    expect(supervisor.wait_for_startup(timeout: 0.01).failure.code).to be == :timeout
    gate.resolve(true)
    expect(supervisor.wait_for_startup(timeout: 2)).to be(:success?)
  ensure
    supervisor&.stop
  end

  it 'releases startup waiters when stopped before binding' do
    gate = Async::Promise.new
    mock(listener).before(:accept) { gate.wait }
    supervisor = start_socket_supervisor
    supervisor.stop
    expect(supervisor.wait_for_startup(timeout: 2).failure.code).to be == :cancelled
  end

  def start_socket_supervisor
    supervisor = RSMP::Supervisor.new(
      supervisor_settings: { 'port' => listener_port, 'ips' => 'all',
                             'default' => { 'sxls' => { 'tlc' => '1.2.1' } } },
      listen_endpoint: listener, log_settings: { 'active' => false }
    )
    supervisor.start
    supervisor
  end

  def send_socket_version(socket)
    protocol = RSMP::Protocol.new(IO::Stream::Buffered.new(socket))
    protocol.write_lines(JSON.generate(
                           'mType' => 'rSMsg', 'type' => 'Version', 'mId' => SecureRandom.uuid,
                           'RSMP' => [{ 'vers' => '3.2.2' }], 'siteId' => [{ 'sId' => 'TEST' }],
                           'SXL' => '1.2.1'
                         ))
    # Receiving the response ensures a proxy exists and has started its reader.
    protocol.read_line
    protocol.read_line
  end

  def expect_socket_eof(socket)
    # Read from the peer itself: local closed? and lifecycle state are insufficient.
    expect do
      Async::Task.current.with_timeout(0.5) { loop { socket.readpartial(4096) } }
    end.to raise_exception(EOFError)
  end

  %i[stop disconnect].each do |operation|
    it "delivers TCP EOF immediately on #{operation} with an active reader" do
      supervisor = start_socket_supervisor
      socket = IO::Endpoint.tcp('127.0.0.1', listener_port).connect
      Async::Task.current.with_timeout(1) { send_socket_version(socket) }

      if operation == :stop
        supervisor.stop
      else
        supervisor.proxies.first.disconnect!
      end

      expect_socket_eof(socket)
    ensure
      socket&.close
      supervisor&.stop
    end
  end

  it 'delivers TCP EOF when stopped while waiting for the first Version message' do
    supervisor = start_socket_supervisor
    accepted = Async::Promise.new
    mock(supervisor).before(:handle_connection) { accepted.resolve(true) }
    socket = IO::Endpoint.tcp('127.0.0.1', listener_port).connect
    accepted.wait(timeout: 5)
    supervisor.stop
    expect_socket_eof(socket)
  ensure
    socket&.close
    supervisor&.stop
  end
end
