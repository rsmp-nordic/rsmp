require 'sus'
require_relative '../../helper'

describe 'A0303' do
  let(:message) do
    {
      'mType' => 'rSMsg',
      'type' => 'Alarm',
      'mId' => 'efb6a4c5-f2ea-4947-9deb-667756926203',
      'ntsOId' => 'KK+AG9998=001TC000',
      'xNId' => '',
      'cId' => 'KK+AG9998=001DL001',
      'aCId' => 'A0303',
      'xACId' => 'ERROR DETECTOR LOGIC OPEN #1',
      'xNACId' => '',
      'aSp' => 'Issue',
      'ack' => 'notAcknowledged',
      'aS' => 'Active',
      'sS' => 'notSuspended',
      'aTs' => '2021-12-13T09:35:25.602Z',
      'cat' => 'D',
      'pri' => '2',
      'rvs' => [
        { 'n' => 'detector', 'v' => '1' },
        { 'n' => 'type', 'v' => 'loop' },
        { 'n' => 'errormode', 'v' => 'on' },
        { 'n' => 'manual', 'v' => 'True' }
      ]
    }
  end

  it 'accepts valid alarm' do
    expect(validate(message)).to be_nil
  end

  it 'rejects an unlisted detector type in an otherwise valid alarm' do
    message.fetch('rvs').find { |item| item['n'] == 'type' }['v'] = 'unlisted'
    expect(validate(message)).to be == [['/rvs/1/v', 'enum']]
    expect(RSMP::Schema.validate(message, core: '3.3.0', tlc: '1.3.0').invalid?).to be == true
  end

  it 'checks alarm values even if the return item carries a command age' do
    message.fetch('rvs')[1].merge!('v' => 'unlisted', 'age' => 'unknown')
    expect(validate(message)).to be == [['/rvs/1/v', 'enum']]
  end

  it 'accepts only empty return lists for alarms without return arguments' do
    message['aCId'] = 'A0001'
    expect(validate(message)).to be == [['/rvs', 'maxItems']]
    message['rvs'] = []
    expect(validate(message)).to be_nil
  end

  RSMP::Schema.versions(:tlc).each do |version|
    it "checks detector alarm names and values against TLC #{version}" do
      message['aCId'] = 'A0301'
      expect(RSMP::Schema.validate(message, core: '3.3.0', tlc: version).valid?).to be == true
      expect(validate(message, version: version)).to be_nil
      item = message.fetch('rvs')[1]
      item['v'] = 'unlisted'
      expect(validate(message, version: version)).to be == [['/rvs/1/v', 'enum']]
      expect(RSMP::Schema.validate(message, core: '3.3.0', tlc: version).invalid?).to be == true
      item.merge!('v' => 'loop', 'n' => 'unexpected')
      expect(RSMP::Schema.validate(message, core: '3.3.0', tlc: version).invalid?).to be == true
    end
  end
end
