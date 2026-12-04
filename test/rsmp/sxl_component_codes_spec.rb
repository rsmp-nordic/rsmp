require_relative '../support/proxy_helper'
require 'tmpdir'

describe 'SXL message codes and component types' do
  include ProxyHelper

  def definition
    {
      'meta' => { 'name' => 'road', 'version' => '1.0.0', 'minimum_core_version' => '3.3.0' },
      'prefix' => 'road/',
      'components' => {
        'controller' => {
          'statuses' => { 'plan/current' => { 'arguments' => { 'value' => { 'type' => 'string' } } } },
          'commands' => { 'plan/set' => { 'command' => 'setValue', 'arguments' => { 'value' => { 'type' => 'integer' } } } },
          'alarms' => { 'fault' => {} }
        },
        'detector' => {}
      }
    }
  end

  def with_road_sxl
    Dir.mktmpdir do |dir|
      sxl = RSMP::Convert::Import::YAML.parse(definition.to_yaml)
      RSMP::Convert::Export::JSONSchema.write(sxl, File.join(dir, '1.0.0'))
      RSMP::Schema.load_schema_type(:road, dir)
      yield
    ensure
      RSMP::Schema.remove_schema_type(:road)
    end
  end

  it 'resolves full wire codes and advertises the same prefix used in the generated schemas' do
    with_road_sxl do
      site = build_site(core_version: '3.3.0', 'sxls' => { 'road' => '1.0.0' },
                        'components' => { 'road/controller' => { 'C1' => {} }, 'road/detector' => { 'D1' => {} } })
      peer = build_supervisor_proxy(site, core_version: '3.3.0').tap(&:build_sxl_interfaces)
      expect(peer.sxl_request_items).to be == [{ 'name' => 'road', 'version' => '1.0.0', 'prefix' => 'road/' }]
      code = 'road/plan/current'
      site.components.fetch('C1').define_singleton_method(:get_status) { |*, **| %w[running recent] }
      request = RSMP::StatusRequest.new('cId' => 'C1', 'sS' => [{ 'sCI' => code, 'n' => 'value' }])
      expect(peer.process_packet(request.attributes.to_json).success?).to be == true
      expect(messages(peer).last.fetch('sS').first.values_at('sCI', 's')).to be == [code, 'running']
      %w[statuses commands alarms].zip([code, 'road/plan/set', 'road/fault']).each do |kind, id|
        expect(RSMP::Schema.sxl_catalogue_item(:road, '1.0.0', kind, id).fetch('component')).to be == 'road/controller'
      end
      alarm = RSMP::AlarmIssue.new('cId' => 'C1', 'aCId' => 'road/fault', 'aTs' => RSMP::Clock.to_s,
                                   'ack' => 'notAcknowledged', 'aS' => 'Active', 'sS' => 'notSuspended',
                                   'cat' => 'D', 'pri' => '2', 'rvs' => [])
      expect(alarm.validate(peer.schemas).valid?).to be == true
      request.attributes.fetch('sS').first['sCI'] = 'plan/current'
      expect(peer.process_packet(request.attributes.to_json).failure?).to be == true
      expect(messages(peer).last.fetch('type')).to be == 'MessageNotAck'
    end
  end

  it 'rejects a known code on the wrong declared component before calling a handler' do
    with_road_sxl do
      site = build_site(core_version: '3.3.0', 'sxls' => { 'road' => '1.0.0' },
                        'components' => { 'road/detector' => { 'D1' => {} } })
      peer = build_supervisor_proxy(site, core_version: '3.3.0').tap(&:build_sxl_interfaces)
      request = RSMP::CommandRequest.new('cId' => 'D1', 'arg' => [{ 'cCI' => 'road/plan/set', 'cO' => 'setValue', 'n' => 'value', 'v' => 3 }])
      expect(peer.process_packet(request.attributes.to_json).failure.message).to be =~ %r{road/detector}
      expect(messages(peer).map { |reply| reply['type'] }).to be == ['MessageNotAck']
    end
  end

  it 'rejects duplicate definitions during import and identifies both owners' do
    source = definition
    source.fetch('components').fetch('detector')['statuses'] = { 'plan/current' => {} }
    expect { RSMP::Convert::Import::YAML.parse(source.to_yaml) }.to raise_exception(RSMP::SXL::Processing::Error, message: be =~ %r{controller/statuses/plan/current.*detector/statuses/plan/current})
  end
end
