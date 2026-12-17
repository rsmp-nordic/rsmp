require_relative '../../support/proxy_helper'

describe 'TLC status wait ownership' do
  include ProxyHelper

  let(:peer) do
    build_site_proxy(core_version: '3.3.0', accepted_sxls: [{ 'name' => 'tlc', 'version' => '1.3.0' }]).tap(&:build_sxl_interfaces)
  end
  let(:item) { { 'sCI' => 'S0014', 'n' => 'status' } }

  def wait_for(plan)
    peer.tlc.wait_for_status("plan #{plan}", [item.merge('s' => plan)], component_id: 'C1', timeout: 2)
  end

  def acknowledge_last
    peer.process_ack(RSMP::MessageAck.new('oMId' => messages(peer).last.fetch('mId')))
  end

  it 'preserves a confirmed subscription and its rate after cancellation' do
    peer.subscribe_to_status!([item.merge('uRt' => '30', 'sOc' => false)], component: 'C1')
    acknowledge_last
    waiter = Async::Task.current.async { wait_for(1) }
    expect(messages(peer).last.fetch('sS').first).to be == item.merge('uRt' => '30', 'sOc' => false)
    acknowledge_last
    waiter.cancel
    expect(messages(peer).map { |message| message['type'] }).to be == %w[StatusSubscribe StatusSubscribe]
  end

  it 'keeps the subscription alive for an overlapping waiter and releases it after the last waiter exits' do
    first = Async::Task.current.async { wait_for(1) }
    acknowledge_last
    second = Async::Task.current.async { wait_for(2) }
    acknowledge_last
    first.cancel
    expect(messages(peer).last.fetch('type')).to be == 'StatusSubscribe'
    update = RSMP::StatusUpdate.new('cId' => 'C1', 'sTs' => RSMP::Clock.to_s,
                                    'sS' => [item.merge('q' => 'recent', 's' => '2')])
    expect(peer.process_packet(update.attributes.to_json).success?).to be == true
    expect(second.wait.success?).to be == true
    expect(messages(peer).count { |message| message['type'] == 'StatusUnsubscribe' }).to be == 1
  end

  it 'retains a permanent subscription whose acknowledgement arrives after the waiter exits' do
    waiter = Async::Task.current.async { wait_for(1) }
    acknowledge_last
    peer.subscribe_to_status!([item.merge('uRt' => '20', 'sOc' => false)], component: 'C1')
    waiter.cancel
    acknowledge_last
    expect(messages(peer).map { |message| message['type'] }).to be == %w[StatusSubscribe StatusSubscribe]
  end
end
