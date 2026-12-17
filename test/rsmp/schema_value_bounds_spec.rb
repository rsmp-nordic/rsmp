require 'rsmp'

describe RSMP::Convert::Export::JSONSchema do
  it 'enforces the numeric bounds in an M0018 command on the wire' do
    command = RSMP::CommandRequest.new(
      'cId' => 'C1', 'ntsOId' => '', 'xNId' => '',
      'arg' => { 'status' => '1', 'plan' => '1', 'securityCode' => '0000' }.map do |name, value|
        { 'cCI' => 'M0018', 'cO' => 'setCycleTime', 'n' => name, 'v' => value }
      end
    )
    %w[1.0.13 1.0.14 1.0.15 1.1.0 1.2.0 1.2.1 1.3.0].each do |version|
      { '0' => false, '1' => true, '0002' => true, '254' => true, '255' => true, '256' => false }.each do |value, valid|
        command.attributes['arg'].first['v'] = value
        expect(command.validate(core: '3.3.0', tlc: version).valid?).to be == valid
      end
    end
  end

  it 'checks each comma-separated integer including leading zeros and negative limits' do
    status = RSMP::StatusResponse.new(
      'cId' => 'C1', 'sTs' => '2024-01-01T10:00:00.000Z',
      'sS' => [{ 'sCI' => 'S0013', 'n' => 'intersection', 'q' => 'recent' }]
    )
    { '-0,000255' => true, '0,1,255' => true, '1,-1' => false, '256,0' => false }.each do |value, valid|
      status.attributes['sS'].first['s'] = value
      expect(status.validate(core: '3.3.0', tlc: '1.3.0').valid?).to be == valid
    end
  end

  it 'applies inclusive bounds to JSON numbers' do
    schema = JSONSchemer.schema(subject.build_value('type' => 'number', 'min' => -1.5, 'max' => 2))
    expect([-1.51, -1.5, 0, 2, 2.01].map { |value| schema.valid?(value) }).to be == [false, true, true, true, false]
  end

  it 'checks decimal strings by numeric value across zero and with one-sided bounds' do
    [
      [-1.25, 2.05, %w[-1.250 0 2.05 2.04999], %w[-1.2501 2.05001 20]],
      [0.03, nil, %w[0.030 1 11.2], %w[0 0.02 -0.02]],
      [nil, -0.03, %w[-0.030 -1], %w[-0.020 -0 1]],
      [10, 10, %w[10 10.00], %w[9.999 10.001 100]]
    ].each do |minimum, maximum, valid, invalid|
      schema = JSONSchemer.schema(subject.build_value({ 'type' => 'number_as_string', 'min' => minimum,
                                                        'max' => maximum }.compact))
      expect(valid.all? { |value| schema.valid?(value) }).to be == true
      expect(invalid.none? { |value| schema.valid?(value) }).to be == true
    end
  end

  it 'validates S0098 binary configuration as base64' do
    status = RSMP::StatusResponse.new(
      'cId' => 'C1', 'sTs' => '2024-01-01T10:00:00.000Z',
      'sS' => [{ 'sCI' => 'S0098', 'n' => 'config', 'q' => 'recent' }]
    )
    { '' => true, 'AQ==' => true, 'AQI=' => true, 'AQID' => true, '{"plan":1}' => false,
      'A===' => false, 'AQ=Z' => false, 'AQI' => false, "AQ==\n" => false, "\nAQ==" => false }.each do |value, valid|
      status.attributes['sS'].first['s'] = value
      expect(status.validate(core: '3.3.0', tlc: '1.3.0').valid?).to be == valid
    end
  end
end
