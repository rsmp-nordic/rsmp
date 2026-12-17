require_relative '../support/async_helper'

describe 'Supervisor first-frame admission' do
  let(:supervisor) do
    RSMP::Supervisor.new(log_settings: { 'active' => false }).tap { |node| node.add_event_receiver(self) }
  end
  let(:events) { [] }

  def receive_event(event)
    events << event
  end

  def reject(frame)
    events.clear
    reply = exchange(frame)
    outcomes = events.map { |event| [event.type, event.failure.code, event.failure.source] }
    expect(outcomes).to be == [%i[connection_rejected handshake_failed peer]]
    expect(supervisor.proxies).to be == []
    reply
  end

  def exchange(frame)
    TCPServer.open('127.0.0.1', 0) do |listener|
      TCPSocket.open('127.0.0.1', listener.local_address.ip_port) do |client|
        client.write(frame)
        client.close_write
        supervisor.handle_connection(listener.accept)
        client.read
      end
    end
  end

  def frame_for(attributes)
    "#{JSON.generate(attributes)}\f"
  end

  it 'reports EOF, incomplete JSON and invalid envelopes as unsuccessful handshakes' do
    ['', '{}', "{\f", "null\f", "{}\f"].each do |frame|
      expect(reject(frame)).to be == ''
    end
  end

  it 'correlates a rejection only to an identifiable message that can be acknowledged' do
    id = RSMP::Message.make_m_id
    attributes = { 'mType' => 'rSMsg', 'type' => 'Version', 'mId' => id, 'siteId' => [] }
    rejected = JSON.parse(reject(frame_for(attributes)).chomp("\f"))
    expect(rejected.slice('type', 'oMId')).to be == { 'type' => 'MessageNotAck', 'oMId' => id }
    expect(reject(frame_for(attributes.merge('mId' => 'invalid')))).to be == ''
    expect(reject(frame_for(attributes.merge('type' => 'MessageAck')))).to be == ''
  end

  it 'rejects identifiable Version frames with a missing or invalid envelope marker' do
    frame = { 'type' => 'Version', 'mId' => RSMP::Message.make_m_id }
    [frame, frame.merge('mType' => 'invalid')].each do |attributes|
      reply = JSON.parse(reject(frame_for(attributes)).chomp("\f"))
      expect(reply.values_at('type', 'oMId')).to be == ['MessageNotAck', frame['mId']]
    end
    expect(reject(frame_for(frame.except('mId')))).to be == ''
  end

  with 'a listener pinned to Core 3.1.3' do
    let(:supervisor) do
      RSMP::Supervisor.new(supervisor_settings: { 'default' => { 'core_version' => '3.1.3' } },
                           log_settings: { 'active' => false }).tap { |node| node.add_event_receiver(self) }
    end

    it 'retains the legacy rejection for an identifiable premature Watchdog' do
      frame = RSMP::Watchdog.new('wTs' => RSMP::Clock.to_s)
      reply = JSON.parse(reject(frame_for(frame.attributes)).chomp("\f"))
      expect(reply.values_at('type', 'oMId')).to be == ['MessageNotAck', frame.m_id]
    end
  end

  it 'requires Version before accepting a site identity' do
    frame = RSMP::Watchdog.new('wTs' => RSMP::Clock.to_s, 'siteId' => [{ 'sId' => 'TLC001' }])
    expect(reject(frame_for(frame.attributes))).to be == ''
  end
end
