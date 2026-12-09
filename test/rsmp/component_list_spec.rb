require_relative '../support/proxy_helper'

describe 'Component lists' do
  with 'Core 3.3.0' do
    include ProxyHelper

    let(:core_version) { '3.3.0' }
    let(:site) do
      build_site(core_version: core_version, 'sxls' => { 'tlc' => '1.3.0' },
                 'components' => { 'device' => { 'a' => {}, 'b' => {} } })
    end

    def inventory_peer(version = core_version, **)
      sxls = [{ 'name' => 'tlc', 'version' => '1.2.1' }]
      build_site_proxy(core_version: version, site_settings: {}, accepted_sxls: sxls, **).tap(&:build_sxl_interfaces)
    end

    def listed(ids)
      RSMP::ComponentList.new('components' => ids.map { |id| { 'id' => id, 'type' => 'device' } })
    end

    def reported_status(id)
      RSMP::StatusUpdate.new('cId' => id, 'sTs' => RSMP::Clock.to_s, 'ntsOId' => '', 'xNId' => '',
                             'sS' => [{ 'sCI' => 'S0014', 'n' => 'status', 's' => '1', 'q' => 'recent' }])
    end

    it 'warns about unsorted IDs and retains their wire order for indexed data' do
      peer = inventory_peer
      warnings = []
      peer.define_singleton_method(:log) { |text, options = {}| warnings << text if options[:level] == :warning }
      [%w[g/2 g/10], %w[g/10 g/2]].each do |ids|
        message = listed(ids)
        expect(peer.process_packet(message.attributes.to_json).success?).to be == true
        expect(messages(peer).last['type']).to be == 'MessageAck'
        expect(peer.components.keys).to be == ids
      end
      expect(warnings.grep(/natural order/).size).to be == 1
    end

    it 'rejects messages for a removed component while acknowledging its replacement list' do
      result = nil
      peer = nil
      removed = reported_status('g/10')
      list = listed(%w[g/2])
      protocol = ProxyHelper::CapturingProtocol.new do |line|
        reply = JSON.parse(line)
        result = peer.process_packet(removed.attributes.to_json) if reply['oMId'] == list.m_id
      end
      peer = inventory_peer(protocol: protocol)
      expect(peer.process_packet(listed(%w[g/2 g/10]).attributes.to_json).success?).to be == true
      expect(peer.process_packet(list.attributes.to_json).success?).to be == true
      expect(result.failure?).to be == true
      expect(messages(peer).last.values_at('type', 'oMId')).to be == ['MessageNotAck', removed.m_id]
      expect(peer.find_component('g/10', build: false)).to be_nil
      expect(peer.components.keys).to be == %w[g/2]
    end

    it 'discards confirmed and pending subscriptions when a component disappears' do
      peer = inventory_peer
      list = [{ 'sCI' => 'S0014', 'n' => 'status', 'uRt' => '0', 'sOc' => true }]
      peer.process_component_list(listed(%w[a b]))
      first = peer.subscribe_to_status!(list, component: 'a')
      peer.process_ack(RSMP::MessageAck.build_from(first))
      subscriptions = peer.instance_variable_get(:@status_subscriptions)
      expect(subscriptions.keys).to be == %w[a]
      pending = peer.subscribe_to_status!(list, component: 'a')
      peer.process_component_list(listed(%w[b]))
      peer.process_component_list(listed(%w[a b]))
      peer.process_ack(RSMP::MessageAck.build_from(pending))
      expect(subscriptions).to be == {}
    end

    it 'rejects alarm and command reports for IDs outside the inventory' do
      peer = inventory_peer
      peer.process_component_list(listed(%w[a]))
      alarm = RSMP::AlarmIssue.new('cId' => 'b', 'aCId' => 'A0301', 'aTs' => RSMP::Clock.to_s,
                                   'ack' => 'notAcknowledged', 'aS' => 'Active', 'sS' => 'notSuspended',
                                   'cat' => 'D', 'pri' => '2', 'rvs' => [])
      command = RSMP::CommandResponse.new('cId' => 'b', 'cTS' => RSMP::Clock.to_s,
                                          'rvs' => [{ 'cCI' => 'M0019', 'n' => 'inputValue', 'v' => 'True', 'age' => 'recent' }])
      [alarm, command].each do |report|
        result = peer.process_packet(report.attributes.to_json)
        expect(result.failure.message).to be =~ /absent from the ComponentList/
        expect(messages(peer).last.values_at('type', 'oMId')).to be == ['MessageNotAck', report.m_id]
      end
      expect(peer.components.keys).to be == %w[a]
    end

    it 'continues to infer components from status traffic on legacy connections' do
      peer = inventory_peer('3.2.2')
      expect(peer.process_packet(reported_status('C2').attributes.to_json).success?).to be == true
      expect(peer.components.fetch('C2').statuses.dig('S0014', 'status', 's').to_i).to be == 1
    end

    with 'responses for an unlisted component' do
      let(:peer) { inventory_peer }
      before { peer.process_component_list(listed(%w[a])) }
      after { expect(peer.components.keys).to be == %w[a] }

      def check_reply(message, accepted:)
        result = peer.process_packet(message.attributes.to_json)
        expect(result.success?).to be == accepted
        reply_type = accepted ? 'MessageAck' : 'MessageNotAck'
        expect(messages(peer).last.values_at('type', 'oMId')).to be == [reply_type, message.m_id]
      end

      it 'accepts only status responses whose items all report the component as undefined' do
        missing = { 'sCI' => 'S0014', 'n' => 'status', 'q' => 'undefined', 's' => nil }
        attributes = { 'cId' => 'b', 'sTs' => RSMP::Clock.to_s }
        check_reply(RSMP::StatusResponse.new(attributes.merge('sS' => [missing])), accepted: true)
        other_items = [missing.merge('q' => 'recent', 's' => '1'), missing.merge('q' => 'unknown'),
                       missing.merge('s' => '1'), missing.except('s')]
        other_items.each do |other|
          check_reply(RSMP::StatusResponse.new(attributes.merge('sS' => [missing, other])), accepted: false)
        end
        check_reply(RSMP::StatusUpdate.new(attributes.merge('sS' => [missing])), accepted: false)
      end

      it 'accepts only command responses whose items all report the component as undefined' do
        missing = { 'cCI' => 'M0019', 'n' => 'inputValue', 'age' => 'undefined', 'v' => nil }
        attributes = { 'cId' => 'b', 'cTS' => RSMP::Clock.to_s }
        check_reply(RSMP::CommandResponse.new(attributes.merge('rvs' => [missing])), accepted: true)
        other_items = [missing.merge('age' => 'recent', 'v' => 'True'), missing.merge('age' => 'unknown'),
                       missing.merge('v' => 'True'), missing.except('v')]
        other_items.each do |other|
          check_reply(RSMP::CommandResponse.new(attributes.merge('rvs' => [missing, other])), accepted: false)
        end
      end
    end

    it 'keeps received component ordering and state across list updates' do
      proxy = build_site_proxy(core_version: core_version)
      proxy.instance_variable_set(:@site_settings, {})
      items = [{ 'id' => 'g/10', 'type' => 'sg', 'name' => 'Ten' },
               { 'id' => 'g/2', 'type' => 'sg', 'name' => 'Two' }]
      proxy.process_component_list(RSMP::ComponentList.new('components' => items))
      original = proxy.components['g/10']
      items.first['name'] = 'Updated'
      proxy.process_component_list(RSMP::ComponentList.new('components' => items))
      expect(proxy.components.keys).to be == %w[g/10 g/2]
      expect(proxy.components['g/10'].object_id).to be == original.object_id
      expect(original.name).to be == 'Updated'
      expect do
        proxy.process_component_list(RSMP::ComponentList.new('components' => [items.first, items.first]))
      end.to raise_exception(RSMP::MessageRejected)
      expect(proxy.components.keys).to be == %w[g/10 g/2]
    end

    it 'uses the component ID when a new or updated component list omits a name' do
      proxy = build_site_proxy(core_version: core_version)
      proxy.instance_variable_set(:@site_settings, {})
      list = RSMP::ComponentList.new('components' => [{ 'id' => 'g/1', 'type' => 'sg' }])
      item = list.attribute('components').first
      expect(proxy.process_packet(JSON.generate(list.attributes)).success?).to be == true
      component = proxy.components['g/1']
      expect(component.name).to be == 'g/1'
      item['name'] = 'Signal group 1'
      proxy.process_component_list(list)
      expect(component.name).to be == 'Signal group 1'
      item.delete('name')
      proxy.process_component_list(list)
      expect(component.name).to be == 'g/1'
      expect(proxy.components['g/1'].object_id).to be == component.object_id
    end

    it 'keeps rejected-SXL components visible and broadcasts component changes only on 3.3' do
      connection = build_supervisor_proxy(site, core_version: core_version).tap(&:build_sxl_interfaces)
      legacy = build_supervisor_proxy(site, core_version: '3.2.2').tap(&:build_sxl_interfaces)
      connection.instance_variable_set(:@accepted_sxls, [])
      site.instance_variable_set(:@proxies, [connection, legacy])
      site.add_component(RSMP::Component.new(node: site, id: 'device/10', type: 'unaccepted/type'))
      site.add_component(RSMP::Component.new(node: site, id: 'device/2', type: 'unaccepted/type'))
      list = messages(connection).select { |message| message['type'] == 'ComponentList' }.last
      expect(list['components'].map { |item| item['id'] }).to be == %w[a b device/2 device/10]
      site.components['device/2'].update_metadata(name: 'renamed')
      site.remove_component('device/10')
      list = messages(connection).select { |message| message['type'] == 'ComponentList' }.last
      expect(list['components'].last['name']).to be == 'renamed'
      expect(messages(legacy)).to be == []
    end
  end
end
