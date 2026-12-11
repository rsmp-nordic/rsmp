require 'rsmp'

describe 'Unavailable status values' do
  [RSMP::StatusResponse, RSMP::StatusUpdate].each do |type|
    %w[3.1.2 3.1.3].each do |core|
      it "round trips #{type} readings with unavailable quality on Core #{core}" do
        schemas = { core: core, tlc: '1.0.7' }
        items = %w[unknown undefined recent].zip([nil, nil, [1]]).map do |quality, value|
          { 'sCI' => 'S0007', 'n' => 'intersection', 'q' => quality, 's' => value }
        end
        message = type.new('cId' => 'C1', 'ntsOId' => '', 'xNId' => '', 'sTs' => '2024-01-01T10:00:00.000Z', 'sS' => items)
        legacy = core == '3.1.2'
        unavailable = legacy ? '' : nil
        qualities = legacy ? %w[unknown unknown recent] : %w[unknown undefined recent]

        2.times { message.encode_for(schemas) }
        expect(message.validate(schemas).valid?).to be == true
        expect(message.attributes.fetch('sS').map { |item| item['q'] }).to be == qualities
        expect(message.attributes.fetch('sS').map { |item| item['s'] }).to be == [unavailable, unavailable, '1']

        message.decode_for(schemas)
        expect(message.attributes.fetch('sS').map { |item| item['s'] }).to be == [nil, nil, [1]]
      end
    end
  end
end
