require 'open3'
require 'tmpdir'
require_relative '../support/proxy_helper'

describe RSMP::OutgoingBuffer do
  include ProxyHelper

  def status
    RSMP::AggregatedStatus.new('aSTS' => RSMP::Clock.to_s, 'se' => Array.new(8, false))
  end

  def connection(buffer = {}, role: 'client', **)
    site = build_site(core_version: '3.3.0', 'connection_role' => role, 'port' => 12_345,
                      'message_buffer' => buffer)
    build_supervisor_proxy(site, core_version: '3.3.0', state: :disconnected, **)
  end

  def persistent_connection(directory, **)
    connection({ 'persistent' => true, 'directory' => directory }, **)
  end

  def queue(peer, count)
    Array.new(count) { peer.send_message!(status).message.m_id }
  end

  it 'buffers in memory by default even when a directory is configured' do
    Dir.mktmpdir do |directory|
      peer = connection({ 'directory' => directory })
      ids = queue(peer, 2)
      expect(peer.message_buffer.map(&:m_id)).to be == ids
      expect(Dir.children(directory)).to be == []
      peer.stop

      restarted = connection({ 'directory' => directory })
      expect(restarted.message_buffer).to be(:empty?)
    ensure
      peer&.stop
      restarted&.stop
    end
  end

  it 'recovers committed events after abrupt process exit and removes replayed events durably' do
    Dir.mktmpdir do |directory|
      script = <<~RUBY
        settings = { 'core_version' => '3.3.0', 'components' => { 'main' => { 'C1' => {} } },
                     'message_buffer' => { 'persistent' => true, 'directory' => ARGV[0] } }
        site = RSMP::Site.new(site_settings: settings, log_settings: { 'active' => false })
        ids = Array.new(3) { site.proxies.first.send_site_aggregated_status.value!.message.m_id }
        STDOUT.write(JSON.generate(ids))
        STDOUT.flush
        exit!(23)
      RUBY
      output, errors, process = Open3.capture3(RbConfig.ruby, '-Ilib', '-rrsmp', '-e', script, directory)
      raise errors unless process.exitstatus == 23

      ids = JSON.parse(output)
      peer = persistent_connection(directory, port: 12_111)
      expect(peer.message_buffer.map(&:m_id)).to be == ids
      configure_proxy(peer, core_version: '3.3.0')
      peer.flush_message_buffer
      expect(messages(peer).map { |message| message['mId'] }).to be == ids
      peer.stop
      reopened = persistent_connection(directory, port: 12_111)
      expect(reopened.message_buffer).to be == []
    ensure
      peer&.stop
      reopened&.stop
    end
  end

  it 'preserves the unwritten tail and queues concurrent events in order when replay is cancelled' do
    Dir.mktmpdir do |directory|
      peer = persistent_connection(directory)
      ids = queue(peer, 3)
      protocol = ProxyHelper::CapturingProtocol.new do |line|
        Async::Promise.new.wait if JSON.parse(line)['mId'] == ids[1]
      end
      configure_proxy(peer, core_version: '3.3.0', protocol: protocol)
      replay = Async { peer.flush_message_buffer }
      live = peer.send_message!(status)
      expect(live.buffered?).to be == true
      replay.stop
      remaining = [*ids.drop(1), live.message.m_id]
      expect(peer.message_buffer.map(&:m_id)).to be == remaining
      peer.stop

      recovered = persistent_connection(directory)
      configure_proxy(recovered, core_version: '3.3.0')
      recovered.flush_message_buffer
      expect(messages(recovered).map { |message| message['mId'] }).to be == remaining
    ensure
      replay&.stop
      peer&.stop
      recovered&.stop
    end
  end

  it 'removes only the in-flight row when a full queue evicts it during a write' do
    peer = connection({ 'max_messages' => 2 })
    ids = queue(peer, 2)
    resume = Async::Promise.new
    protocol = ProxyHelper::CapturingProtocol.new { |line| resume.wait if JSON.parse(line)['mId'] == ids.first }
    configure_proxy(peer, core_version: '3.3.0', protocol: protocol)
    replay = Async { peer.flush_message_buffer }
    concurrent = peer.send_message!(status)
    expect(concurrent.buffered?).to be == true
    resume.resolve(true)
    replay.wait
    expect(messages(peer).map { |message| message['mId'] }).to be == [*ids, concurrent.message.m_id]
    expect(peer.message_buffer).to be == []
  ensure
    replay&.stop
    peer&.stop
  end

  it 'keys reverse-role queues by source IP and prevents competing owners from replaying the same queue' do
    Dir.mktmpdir do |directory|
      first = persistent_connection(directory, port: 46_000, role: 'server')
      id = queue(first, 1).first
      second = persistent_connection(directory, port: 46_001, role: 'server')
      expect { second.flush_message_buffer }.to raise_exception(RSMP::ConfigurationError)
      unrelated = persistent_connection(directory, port: 46_000)
      expect(unrelated.message_buffer).to be == []
      first.stop
      expect(second.message_buffer.map(&:m_id)).to be == [id]
    ensure
      first&.stop
      second&.stop
      unrelated&.stop
    end
  end

  it 'reopens the queue for the same logical supervisor after a port change' do
    Dir.mktmpdir do |directory|
      first = persistent_connection(directory, port: 46_001, role: 'server', peer_key: 'A')
      ids = queue(first, 1)
      first.stop
      other = persistent_connection(directory, port: 46_001, role: 'server', peer_key: 'B')
      expect(other.message_buffer).to be == []
      returned = persistent_connection(directory, port: 46_002, role: 'server', peer_key: 'A')
      expect(returned.message_buffer.map(&:m_id)).to be == ids
    ensure
      first&.stop
      other&.stop
      returned&.stop
    end
  end

  it 'sends a live status excluded from outage buffering after the backlog' do
    peer = connection({ 'statuses' => false })
    ids = queue(peer, 2)
    resume = Async::Promise.new
    protocol = ProxyHelper::CapturingProtocol.new { |line| resume.wait if JSON.parse(line)['mId'] == ids.first }
    configure_proxy(peer, core_version: '3.3.0', protocol: protocol)
    replay = Async { peer.flush_message_buffer }
    update = RSMP::StatusUpdate.new('cId' => 'a', 'sTs' => RSMP::Clock.to_s,
                                    'sS' => [{ 'sCI' => 'S0001', 'n' => 'signalgroupstatus', 's' => 'A', 'q' => 'recent' }])
    sender = Async { peer.send_message!(update) }
    expect(messages(peer).map { |message| message['mId'] }).to be == [ids.first]
    resume.resolve(true)
    replay.wait
    expect(sender.wait.sent?).to be == true
    expect(messages(peer).map { |message| message['mId'] }).to be == [*ids, update.m_id]
  ensure
    replay&.stop
    sender&.stop
    peer&.stop
  end
end
