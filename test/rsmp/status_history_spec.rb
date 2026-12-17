require_relative '../support/proxy_helper'

describe 'Supervisor status history' do
  include ProxyHelper

  def receiver(version)
    sxls = [{ 'name' => 'tlc', 'version' => '1.2.1' }]
    build_site_proxy(core_version: version, site_settings: {}, accepted_sxls: sxls).tap do |peer|
      peer.setup_components('main' => { 'C1' => {} })
      peer.build_sxl_interfaces
    end
  end

  def timestamp(second)
    format('2025-01-01T10:00:%02d.000Z', second)
  end

  def status(klass, second, values, quality: 'recent')
    items = values.map { |name, value| { 'sCI' => 'S0014', 'n' => name, 's' => value, 'q' => quality } }
    klass.new('cId' => 'C1', 'sTs' => timestamp(second), 'sS' => items, 'ntsOId' => '', 'xNId' => '')
  end

  def aggregate(version, second, bit, id: 'C1')
    bits = Array.new(8, false)
    bits[bit] = true
    attributes = { 'aSTS' => timestamp(second), 'se' => version == '3.1.2' ? bits.map(&:to_s) : bits }
    attributes.merge!('cId' => id, 'ntsOId' => '', 'xNId' => '', 'fP' => nil, 'fS' => nil) unless version == '3.3.0'
    RSMP::AggregatedStatus.new(attributes)
  end

  it 'accepts a valid plan update without rewriting the remote controller type' do
    peer = receiver('3.3.0')
    list = RSMP::ComponentList.new('components' => [{ 'id' => 'C1', 'type' => 'traffic_light_controller' }])
    expect(peer.process_packet(list.attributes.to_json).success?).to be == true

    update = status(RSMP::StatusUpdate, 30, { 'status' => '3' })
    expect(peer.process_packet(update.attributes.to_json).success?).to be == true
    expect(peer.components.fetch('C1').component_type).to be == 'traffic_light_controller'
    expect(peer.tlc.current_plan).to be == 3
    expect(messages(peer).last.values_at('type', 'oMId')).to be == ['MessageAck', update.m_id]
  end

  it 'rejects out-of-range plan values for a listed controller' do
    peer = receiver('3.3.0')
    list = RSMP::ComponentList.new('components' => [{ 'id' => 'C1', 'type' => 'main' }])
    expect(peer.process_packet(list.attributes.to_json).success?).to be == true

    update = status(RSMP::StatusUpdate, 30, { 'status' => '256' })
    expect(peer.process_packet(update.attributes.to_json).failure?).to be == true
    expect(messages(peer).last.values_at('type', 'oMId')).to be == ['MessageNotAck', update.m_id]
  end

  it 'reserves the first live repeat for the subscription and prefers live quality at equal timestamps' do
    peer = receiver('3.2.2')
    current = status(RSMP::StatusUpdate, 30, { 'status' => '3' })
    expect(peer.process_packet(current.attributes.to_json).success?).to be == true
    request = peer.subscribe_to_status!([{ 'sCI' => 'S0014', 'n' => 'status', 'uRt' => '0', 'sOc' => true }], component: 'C1')
    peer.process_ack(RSMP::MessageAck.build_from(request))
    [status(RSMP::StatusUpdate, 10, { 'status' => '3' }),
     status(RSMP::StatusUpdate, 30, { 'status' => '2' }, quality: 'old')].each do |buffered|
      expect(peer.process_packet(buffered.attributes.to_json).success?).to be == true
    end
    expect(peer.tlc.current_plan).to be == 3
    expect(peer.components.fetch('C1').statuses.dig('S0014', 'status', 'q')).to be == 'recent'
    expect(peer.process_packet(status(RSMP::StatusUpdate, 31, { 'status' => '3' }).attributes.to_json).success?).to be == true
    expect(peer.process_packet(status(RSMP::StatusUpdate, 32, { 'status' => '3' }).attributes.to_json).failure?).to be == true
  end

  it 'rejects invalid aggregate timestamps even when schema checks are disabled' do
    peer = build_site_proxy(core_version: '3.3.0', site_settings: { 'skip_validation' => ['AggregatedStatus'] })
    frame = aggregate('3.3.0', 30, 0)
    frame.attributes['aSTS'] = 7
    expect(peer.process_packet(frame.attributes.to_json).failure?).to be == true
    expect(messages(peer).last['type']).to be == 'MessageNotAck'
    expect(peer.site_aggregated_status).to be_nil
  end

  %w[3.1.2 3.2.2 3.3.0].each do |version|
    it "retains current status per field and delivers buffered updates and responses on Core #{version}" do
      peer = receiver(version)
      queue = RSMP::Queue.new(peer, filter: RSMP::Filter.new)
      queue.start
      current = status(RSMP::StatusUpdate, 30, { 'status' => '3' })
      replay = status(RSMP::StatusUpdate, 10, { 'status' => '1', 'source' => 'forced' })
      response = status(RSMP::StatusResponse, 20, { 'status' => '2' })
      frames = [current, replay, response]
      frames.each { |frame| expect(peer.process_packet(frame.attributes.to_json).success?).to be == true }
      cache = peer.components.fetch('C1').statuses.fetch('S0014')
      expect(cache.dig('status', 's').to_i).to be == 3
      expect(cache.dig('source', 's')).to be == 'forced'
      expect(peer.tlc.current_plan).to be == 3
      expect(peer.tlc.plan_source).to be == 'forced'
      expect(queue.messages.map(&:m_id) & frames.map(&:m_id)).to be == frames.map(&:m_id)
      expect(messages(peer).map { |reply| reply.values_at('type', 'oMId') }).to be == frames.map { |frame| ['MessageAck', frame.m_id] }
    end

    it "accepts replayed aggregates without rolling back live state on Core #{version}" do
      peer = receiver(version)
      queue = RSMP::Queue.new(peer, filter: RSMP::Filter.new(type: 'AggregatedStatus'))
      queue.start
      frames = [aggregate(version, 30, 0), aggregate(version, 10, 4)]
      frames << aggregate(version, 5, 6, id: 'C2') unless version == '3.3.0'
      frames.each { |frame| expect(peer.process_packet(frame.attributes.to_json).success?).to be == true }
      bits = if version == '3.3.0'
               peer.site_aggregated_status
             else
               expect(peer.components.fetch('C2').aggregated_status).to be == [:rest]
               peer.components.fetch('C1').aggregated_status_bools
             end
      expect(bits.values_at(0, 4)).to be == [true, false]
      expect(queue.messages.map(&:m_id)).to be == frames.map(&:m_id)
      expect(messages(peer).map { |reply| reply.values_at('type', 'oMId') }).to be == frames.map { |frame| ['MessageAck', frame.m_id] }
    end
  end
end
