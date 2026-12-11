require_relative '../support/proxy_helper'

describe 'Alarm acknowledgement exchange' do
  include ProxyHelper

  RSMP::Schema.core_versions.each do |version|
    it "acknowledges an active site alarm and reports the resulting state on Core #{version}" do
      site = build_site(core_version: version, 'components' => { 'main' => { 'C1' => {} } },
                        'sxls' => { 'tlc' => '1.0.7' })
      site.main.activate_alarm('A0001')
      equipment = build_supervisor_proxy(site, core_version: version).tap(&:build_sxl_interfaces)
      site.proxies << equipment
      supervisor = build_site_proxy(core_version: version, accepted_sxls: [{ 'name' => 'tlc', 'version' => '1.0.7' }])
      supervisor.build_sxl_interfaces

      request = supervisor.send_alarm_acknowledgement!('C1', 'A0001')
      wire = messages(supervisor).last
      expect(request).to be_a(RSMP::AlarmAcknowledge)
      expect(wire.keys & %w[ack aS sS aTs cat pri rvs]).to be == []
      expect(equipment.process_packet(wire.to_json).success?).to be == true
      ack, report = messages(equipment)
      expect(ack.values_at('type', 'oMId')).to be == ['MessageAck', request.m_id]
      expect(report.values_at('type', 'aSp', 'ack', 'aS')).to be == %w[Alarm Acknowledge Acknowledged Active]
      expect(site.main.get_alarm_state('A0001').acknowledged).to be == true
      expect(supervisor.process_packet(report.to_json).success?).to be == true
      expect(supervisor.find_component('C1').get_alarm_state('A0001').acknowledged).to be == true

      schemas = { core: version, tlc: '1.0.7' }
      expect(RSMP::Schema.validate(report.except('aTs'), schemas).invalid?).to be == true
      timestamped_request = wire.merge('aTs' => report.fetch('aTs'))
      expect(RSMP::Schema.validate(timestamped_request, schemas).valid?).to be == (version != '3.3.0')
      expect(RSMP::Schema.validate(wire.merge('aTs' => 'bad'), schemas).invalid?).to be == true
    end
  end
end
