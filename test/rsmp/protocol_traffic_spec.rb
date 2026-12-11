require 'rsmp'
require 'stringio'

describe RSMP::Protocol do
  let(:frames) { [] }

  def observe(*observation)
    frames << observation
  end

  it 'accepts EOF between frames and rejects EOF before the delimiter' do
    protocol = RSMP::Protocol.new(StringIO.new("{}\f{}"), traffic_observer: self)
    expect(protocol.read_line).to be == '{}'
    expect { protocol.peek_line }.to raise_exception(RSMP::Protocol::FrameError)
    expect(frames).to be == [[:received, nil, 2, 3]]
    expect(RSMP::Protocol.new(StringIO.new).read_line).to be_nil
  end

  it 'counts payload bytes independently for consecutive frames' do
    protocol = RSMP::Protocol.new(StringIO.new("\u00f8\f{}\fabcd\f"), max_payload_bytes: 2)
    expect(protocol.read_line).to be == "\u00f8"
    expect(protocol.read_line).to be == '{}'
    expect { protocol.read_line }.to raise_exception(RSMP::Protocol::FrameError, message: be =~ /2 bytes/)
  end

  it 'applies node frame limits to protocols built by either role' do
    settings = { 'framing' => { 'max_payload_bytes' => 3 } }
    site = RSMP::Site.new(site_settings: settings)
    supervisor = RSMP::Supervisor.new(supervisor_settings: settings)
    [site, supervisor].each do |node|
      protocol = node.build_protocol(StringIO.new("1234\f"))
      expect { protocol.read_line }.to raise_exception(RSMP::Protocol::FrameError)
    end
    expect { RSMP::Site.new(site_settings: { 'framing' => { 'frame_timeout' => 0 } }) }.to raise_exception(RSMP::ConfigurationError)
  end

  it 'reports a partial frame as a peer protocol failure in an established reader' do
    protocol = RSMP::Protocol.new(StringIO.new('{}'))
    proxy = RSMP::Proxy.new(protocol: protocol, stream: Object.new, log_settings: { 'active' => false })
    failure = proxy.read_protocol_line.failure
    expect(failure.code).to be == :invalid_frame
    expect(failure.source).to be == :peer
    expect(failure.context[:reason]).to be == :protocol_failure
  end

  it 'waits for the first byte on an idle connection and bounds the rest of each frame' do
    input, output = IO.pipe
    protocol = RSMP::Protocol.new(IO::Stream::Buffered.new(input), frame_timeout: 0.03)
    reader = Async { protocol.read_line }
    Async::Task.current.sleep(0.06)
    output.write('{}')
    Async::Task.current.yield
    output.write("\f")
    expect(reader.wait).to be == '{}'
    output.write('{')
    expect { protocol.read_line }.to raise_exception(RSMP::Protocol::FrameTimeout)
  ensure
    reader&.stop
    input&.close
    output&.close
  end

  it 'observes the original bytes once across peeks and reads, including malformed input' do
    version = JSON.generate('type' => 'Version', 'siteId' => "\u00d8")
    stream = StringIO.new("#{version}\f{bad}\fnull\f")
    protocol = RSMP::Protocol.new(stream, traffic_observer: self)
    expect(protocol.peek_line).to be == version
    expect(protocol.peek_line).to be == version
    expect(protocol.read_line).to be == version
    expect(protocol.read_line).to be == '{bad}'
    expect(protocol.read_line).to be == 'null'
    expect(protocol.read_line).to be_nil
    expect(frames).to be == [
      [:received, 'Version', version.bytesize, version.bytesize + 1],
      [:received, nil, 5, 6], [:received, nil, 4, 5]
    ]
  end

  it 'counts successfully written frames even when the message would fail validation' do
    stream = StringIO.new
    protocol = RSMP::Protocol.new(stream, traffic_observer: self)
    payload = '{"type":"MessageNotAck"}'
    protocol.write_lines(payload)
    stream.close
    expect { protocol.write_lines(payload) }.to raise_exception(IOError)
    expect(stream.string).to be == "#{payload}\f"
    expect(frames).to be == [[:sent, 'MessageNotAck', payload.bytesize, stream.string.bytesize]]
  end
end
