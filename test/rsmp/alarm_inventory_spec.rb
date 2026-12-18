require_relative '../support/proxy_helper'

describe 'Site alarm inventory' do
  include ProxyHelper

  def equipment(version)
    site = RSMP::TLC::TrafficControllerSite.new(
      site_settings: { 'core_version' => version, 'sxls' => { 'tlc' => '1.0.7' },
                       'components' => { 'main' => { 'C1' => {} }, 'detector_logic' => { 'D1' => {}, 'D2' => {} } } },
      log_settings: { 'active' => false }
    )
    build_supervisor_proxy(site, core_version: version).tap(&:build_sxl_interfaces)
  end

  RSMP::Schema.core_versions.each do |version|
    it "returns only the requested component and alarm on Core #{version}" do
      peer = equipment(version)
      peer.site.components['D2'].activate_alarm('A0301')
      peer.site.components['D1'].activate_alarm('A0302')
      request = RSMP::AlarmRequest.new('cId' => 'D1', 'aCId' => 'A0301')
      if Gem::Version.new(version) < Gem::Version.new('3.1.5')
        expect(peer.process_packet(request.attributes.to_json).failure?).to be == true
        expect(messages(peer).map { |message| message['type'] }).to be == ['MessageNotAck']
        next
      end
      expect(peer.process_packet(request.attributes.to_json).success?).to be == true
      expect(messages(peer).map { |message| message['type'] }).to be == %w[MessageAck Alarm]
      expect(messages(peer).last.values_at('cId', 'aCId', 'aS')).to be == %w[D1 A0301 inActive]
      expect(peer.site.components['D1'].alarms.keys.sort).to be == %w[A0301 A0302]
    end
  end

  it 'rejects a supported code requested for a different component type' do
    peer = equipment('3.3.0')
    request = RSMP::AlarmRequest.new('cId' => 'C1', 'aCId' => 'A0301')
    expect(peer.process_packet(request.attributes.to_json).failure?).to be == true
    expect(messages(peer).map { |message| message['type'] }).to be == ['MessageNotAck']
    expect(peer.site.components['C1'].alarms).to be == {}
  end

  %w[3.1.2 3.1.3 3.1.4 3.2.2 3.3.0].each do |version|
    it "synchronizes the component-specific inventory required by Core #{version}" do
      peer = equipment(version)
      peer.site.components['D1'].suspend_alarm('A0301')
      peer.site.components['D2'].activate_alarm('A0302')
      peer.send_active_alarms
      inventory = messages(peer).map { |item| item.values_at('cId', 'aCId') }
      if %w[3.1.2 3.1.3].include?(version)
        expect(inventory.sort).to be == [%w[D1 A0301], %w[D2 A0302]]
      else
        path = File.join(RSMP::Schema.schema_root_path, 'tlc/1.0.7/source/sxl.yaml')
        types = YAML.safe_load_file(path).fetch('objects')
        expected = { 'C1' => 'Traffic Light Controller', 'D1' => 'Detector logic', 'D2' => 'Detector logic' }.flat_map do |id, type|
          types.fetch(type).fetch('alarms').keys.map { |code| [id, code] }
        end
        expect(inventory.sort).to be == expected.sort
        unseen = messages(peer).find { |item| item.values_at('cId', 'aCId') == %w[C1 A0002] }
        expect(unseen&.values_at('aS', 'pri', 'cat')).to be == %w[inActive 3 D]
      end
    end
  end
end
