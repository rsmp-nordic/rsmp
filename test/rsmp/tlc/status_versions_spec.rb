require 'tmpdir'
require_relative '../../support/proxy_helper'

describe 'Negotiated TLC status values' do
  include ProxyHelper

  def with_primary_sxl(version)
    Dir.mktmpdir do |root|
      directory = File.join(root, version)
      Dir.mkdir(directory)
      File.write(File.join(directory, 'rsmp.json'), '{}')
      File.write(File.join(directory, 'sxl_index.json'), { meta: {}, statuses: { 'S9900' => {} } }.to_json)
      RSMP::Schema.load_schema_type(:ancillary, root)
      begin
        yield
      ensure
        RSMP::Schema.remove_schema_type(:ancillary)
      end
    end
  end

  def build_peer(core, tlc, primary = nil)
    site = RSMP::TLC::TrafficControllerSite.new(
      site_settings: { 'core_version' => core, 'sxls' => { 'tlc' => tlc }, 'components' => { 'main' => { 'C1' => {} } } },
      log_settings: { 'active' => false }
    )
    accepted = [{ 'name' => 'tlc', 'version' => tlc }]
    accepted.unshift({ 'name' => 'ancillary', 'version' => primary }) if primary
    build_supervisor_proxy(site, core_version: core, accepted_sxls: accepted).tap(&:build_sxl_interfaces)
  end

  def process(peer, type, items)
    request = type.new('cId' => 'C1', 'sS' => items)
    peer.apply_nts_message_attributes(request)
    expect(peer.process_packet(request.attributes.to_json).success?).to be == true
  end

  RSMP::Schema.versions(:tlc).each do |tlc|
    legacy = Gem::Version.new(tlc) < Gem::Version.new('1.1.0')
    core = legacy ? '3.1.2' : '3.3.0'

    it "reports an inactive emergency stage within the TLC #{tlc} range" do
      peer = build_peer(core, tlc)
      items = %w[status emergencystage].map { |name| { 'sCI' => 'S0006', 'n' => name } }
      process(peer, RSMP::StatusRequest, items)

      values = messages(peer).last.fetch('sS').map { |item| item.values_at('s', 'q') }
      expect(values).to be == [%w[False recent], legacy ? ['', 'unknown'] : %w[0 recent]]
    end

    it "starts in traffic situation 1 for TLC #{tlc}" do
      peer = build_peer(core, tlc)
      process(peer, RSMP::StatusRequest, [{ 'sCI' => 'S0015', 'n' => 'status' }])

      expect(messages(peer).last.fetch('sS').first.values_at('s', 'q')).to be == %w[1 recent]
    end
  end

  %w[1.0.15 1.1.0 1.2.0 1.2.1 1.3.0].each do |tlc|
    it "returns the S0098 configuration as strict Base64 for TLC #{tlc}" do
      peer = build_peer('3.3.0', tlc)
      process(peer, RSMP::StatusRequest, [{ 'sCI' => 'S0098', 'n' => 'config' }])

      item = messages(peer).last.fetch('sS').first
      expect(item.fetch('q')).to be == 'recent'
      config = JSON.parse(Base64.strict_decode64(item.fetch('s')))
      expect(config.dig('components', 'main')).to have_keys('C1')
    end
  end

  [%w[3.2.2 1.0.7 2.0.0 nobody], %w[3.3.0 1.1.0 1.0.0 0]].each do |core, tlc, primary, expected|
    it "reads direct, periodic and change-triggered operator statuses using TLC #{tlc}" do
      with_primary_sxl(primary) do
        peer = build_peer(core, tlc, primary)
        items = %w[S0091 S0092].map { |code| { 'sCI' => code, 'n' => 'user' } }
        process(peer, RSMP::StatusRequest, items)
        subscriptions = items.map { |item| item.merge('uRt' => '10', 'sOc' => true) }
        process(peer, RSMP::StatusSubscribe, subscriptions)
        start = peer.get_status_subscribe_interval('C1', 'S0091', 'user').fetch(:last_sent_at)
        peer.status_update_timer(start + 1)
        peer.status_update_timer(start + 10)

        replies = messages(peer).reject { |message| message['type'] == 'MessageAck' }
        expect(replies.map { |message| message['type'] }).to be == %w[StatusResponse StatusUpdate StatusUpdate]
        replies.each do |reply|
          expect(reply.fetch('sS').map { |item| item.values_at('sCI', 's') }).to be == [['S0091', expected], ['S0092', expected]]
        end
      end
    end
  end

  RSMP::Schema.versions(:tlc).each do |tlc|
    it "reports inactive emergency stages within the TLC #{tlc} range" do
      legacy = Gem::Version.new(tlc) < Gem::Version.new('1.1.0')
      core = legacy ? '3.1.2' : '3.3.0'
      peer = build_peer(core, tlc)
      items = %w[status emergencystage].map { |name| { 'sCI' => 'S0006', 'n' => name } }
      process(peer, RSMP::StatusRequest, items)
      values = messages(peer).last.fetch('sS').map { |item| item.values_at('s', 'q') }
      expect(values).to be == [%w[False recent], legacy ? ['', 'unknown'] : %w[0 recent]]
    end
  end
end
