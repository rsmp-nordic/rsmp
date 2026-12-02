require 'rsmp'
require 'stringio'

describe RSMP::Protocol do
  let(:frames) { [] }

  def observe(*observation)
    frames << observation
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
