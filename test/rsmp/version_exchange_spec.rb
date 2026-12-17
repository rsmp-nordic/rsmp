require_relative '../support/proxy_helper'

describe 'Acknowledgements before Version exchange' do
  include ProxyHelper

  def peers(version, protocol)
    settings = { 'core_version' => version }
    [build_site_proxy(core_version: nil, site_settings: settings, protocol: protocol, version_determined: false),
     build_supervisor_proxy(build_site(core_version: version), core_version: nil, protocol: protocol, version_determined: false)]
  end

  %w[3.1.2 3.1.3 3.1.4 3.3.0].each do |version|
    it "applies Core #{version} pre-exchange acknowledgement rules to valid and invalid Watchdogs in both roles" do
      watchdog = RSMP::Watchdog.new('wTs' => RSMP::Clock.to_s)
      [watchdog.attributes, watchdog.attributes.except('wTs')].each do |attributes|
        protocol = ProxyHelper::CapturingProtocol.new
        peers(version, protocol).each do |peer|
          expect(peer.process_packet(attributes.to_json).failure?).to be == true
          expected = %w[3.1.2 3.1.3].include?(version) ? [['MessageNotAck', watchdog.m_id]] : []
          expect(protocol.messages.map { |reply| reply.values_at('type', 'oMId') }).to be == expected
          protocol.messages.clear
        end
      end
    end
  end

  it 'correlates an identifiable malformed Version before a Core version has been selected' do
    attributes = { 'type' => 'Version', 'mId' => RSMP::Message.make_m_id }
    [attributes, attributes.except('mId'), attributes.merge('mId' => 'bad')].each do |frame|
      protocol = ProxyHelper::CapturingProtocol.new
      peers('3.3.0', protocol).each do |peer|
        expect(peer.process_packet(frame.to_json).failure?).to be == true
        expected = frame == attributes ? [['MessageNotAck', attributes['mId']]] : []
        expect(protocol.messages.map { |reply| reply.values_at('type', 'oMId') }).to be == expected
        protocol.messages.clear
      end
    end
  end
end
