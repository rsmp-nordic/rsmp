require 'rsmp'
require 'tmpdir'

describe 'SXL YAML scheme version 2' do
  let(:exporter) { RSMP::Convert::Export::JSONSchema }
  let(:meta) { { 'name' => 'example', 'version' => '1.0.0', 'minimum_core_version' => '3.3.0', 'sxl_scheme_version' => 2 } }

  def catalogue(value, types: {}, message: {})
    source = { 'meta' => meta, 'types' => types, 'components' => { 'unit' => {
      'alarms' => { 'A0001' => { 'arguments' => { 'reading' => value } }.merge(message) }
    } } }
    RSMP::Convert::Import::YAML.parse(source.to_json)
  end

  def generated(value, **)
    Dir.mktmpdir do |dir|
      exporter.write(catalogue(value, **), dir)
      schema = JSONSchemer.schema(Pathname.new(File.join(dir, 'alarms/A0001.json')))
      index = JSON.parse(File.read(File.join(dir, 'sxl_index.json')))
      yield schema, index.dig('alarms', 'A0001', 'required', 'reading')
    end
  end

  it 'requires named arguments by default and keeps nested required independent of optional' do
    fields = { 'optional' => { 'type' => 'string' }, 'settings' => {
      'type' => 'object', 'properties' => { 'mode' => { 'type' => 'string' }, 'label' => { 'type' => 'string' } },
      'required' => ['mode']
    } }
    Dir.mktmpdir do |dir|
      exporter.write(catalogue({}, message: { 'arguments' => fields, 'optional' => ['optional'] }), dir)
      index = JSON.parse(File.read(File.join(dir, 'sxl_index.json'))).dig('alarms', 'A0001')
      expect(index.fetch('required').keys).to be == ['settings']
      expect(index.fetch('optional').keys).to be == ['optional']
      schema = JSONSchemer.schema(Pathname.new(File.join(dir, 'alarms/alarms.json')))
      alarm = { 'aCId' => 'A0001', 'rvs' => [{ 'n' => 'settings', 'v' => { 'mode' => 'auto' } }] }
      expect(schema.valid?(alarm)).to be == true
      expect(schema.valid?(alarm.merge('rvs' => []))).to be == false
      alarm.fetch('rvs').first['v'] = {}
      expect(schema.valid?(alarm)).to be == false
    end
  end

  it 'rejects malformed or unknown optional names at the message location' do
    [nil, 'reading', [1], ['missing'], %w[reading reading]].each do |optional|
      expect { exporter.generate(catalogue({}, message: { 'optional' => optional })) }.to raise_exception(ArgumentError, message: be =~ %r{unit/alarms/A0001/optional})
    end
  end

  it 'resolves a named schema with encoded tuple positions and typed trailing items' do
    types = { 'count' => { 'type' => 'integer_as_string', 'minimum' => 1 },
              'row' => { 'type' => 'array', 'prefixItems' => [{ 'type' => 'count' }],
                         'items' => { 'type' => 'object', 'properties' => { 'flag' => { 'type' => 'boolean_as_string' } },
                                      'required' => ['flag'] } } }
    value = { 'n' => 'reading', 'v' => ['1', { 'flag' => 'True' }] }
    generated({ 'type' => 'row' }, types: types) do |schema, descriptor|
      expect(schema.valid?(value)).to be == true
      expect(schema.valid?(value.merge('v' => ['0']))).to be == false
      expect(schema.valid?(value.merge('v' => ['1', {}]))).to be == false
      ruby_value = [1, { 'flag' => true }]
      expect(RSMP::Message.encode_sxl_value(ruby_value, descriptor)).to be == value['v']
      expect(RSMP::Message.decode_sxl_value(value['v'], descriptor)).to be == ruby_value
    end
  end

  it 'validates and transforms a finite value of a recursive named type' do
    types = { 'node' => { 'type' => 'object', 'properties' => {
      'count' => { 'type' => 'integer_as_string' }, 'next' => { 'type' => 'node' }
    } } }
    generated({ 'type' => 'node' }, types: types) do |schema, descriptor|
      wire = { 'count' => '1', 'next' => { 'count' => '2' } }
      native = { 'count' => 1, 'next' => { 'count' => 2 } }
      expect(schema.valid?({ 'n' => 'reading', 'v' => wire })).to be == true
      expect(RSMP::Message.encode_sxl_value(native, descriptor)).to be == wire
      expect(RSMP::Message.decode_sxl_value(wire, descriptor)).to be == native
    end
  end

  it 'checks inclusive bounds on each integer encoded in a list' do
    value = { 'type' => 'integer_list_as_string', 'list_as_string_items' => { 'minimum' => 0, 'maximum' => 255 } }
    generated(value) do |schema, _|
      %w[0 255 0,255,1].each do |wire|
        expect(schema.valid?({ 'n' => 'reading', 'v' => wire })).to be == true
      end
      %w[-1,0 1,256,2 0,-1].each do |wire|
        expect(schema.valid?({ 'n' => 'reading', 'v' => wire })).to be == false
      end
    end
  end

  it 'combines one-sided decimal list bounds on a named type and its use in an array' do
    types = { 'readings' => { 'type' => 'number_list_as_string', 'list_as_string_items' => { 'minimum' => -1.5 } } }
    value = { 'type' => 'array', 'items' => { 'type' => 'readings', 'list_as_string_items' => { 'maximum' => 2.25 } } }
    generated(value, types: types) do |schema, _|
      expect(schema.valid?({ 'n' => 'reading', 'v' => ['-1.5,2.25'] })).to be == true
      %w[0,-1.51 2.251,0].each do |wire|
        expect(schema.valid?({ 'n' => 'reading', 'v' => [wire] })).to be == false
      end
    end
  end

  it 'reports misplaced and unsupported encoded list constraints at the source keyword' do
    list = { 'type' => 'integer_list_as_string' }
    [nil, [], { 'enum' => ['1'] }, { 'enum' => [1.5] }, { 'minimum' => '1' }].each do |items|
      expect { exporter.generate(catalogue(list.merge('list_as_string_items' => items))) }.to raise_exception(
        ArgumentError, message: be =~ %r{arguments/reading/list_as_string_items}
      )
    end
    %w[array integer_as_string boolean_list_as_string].each do |type|
      expect { exporter.generate(catalogue({ 'type' => type, 'list_as_string_items' => {} })) }.to raise_exception(
        ArgumentError, message: be =~ %r{arguments/reading/list_as_string_items}
      )
    end
    expect { exporter.generate(catalogue(list.merge('minimum' => 0))) }.to raise_exception(
      ArgumentError, message: be =~ %r{arguments/reading/minimum: .*list_as_string_items}
    )
  end

  it 'matches integer list enum codes exactly and applies item bounds alongside the enum' do
    items = { 'enum' => [-5, -2, 0, 3, 10], 'minimum' => -2, 'maximum' => 3 }
    generated({ 'type' => 'integer_list_as_string', 'list_as_string_items' => items }) do |schema, _|
      %w[0 -2,3,0 3,3].each do |wire|
        expect(schema.valid?({ 'n' => 'reading', 'v' => wire })).to be == true
      end
      ['03', '-0', '+3', '2', '3,2', '0,-5', '10,0', '0,'].each do |wire|
        expect(schema.valid?({ 'n' => 'reading', 'v' => wire })).to be == false
      end
    end
  end

  it 'matches each encoded string against literal enum values and preserves sibling constraints' do
    tokens = ['a.b', 'a|b', 'x+y', 'c\\d', 'a b-c', '($)^[]{}*?', "bl\u00e5"]
    types = { 'labels' => { 'type' => 'string_list_as_string' } }
    value = { 'type' => 'labels', 'list_as_string_items' => { 'enum' => tokens }, 'pattern' => '^(?!x)' }
    generated(value, types: types) do |schema, _|
      [(tokens - ['x+y']).join(','), 'a.b,x+y,a.b', 'a|b'].each do |wire|
        expect(schema.valid?({ 'n' => 'reading', 'v' => wire })).to be == true
      end
      ['', 'x+y', 'axb', 'a', 'unknown,a.b', 'a.b,unknown', ',a.b', 'a.b,', 'a.b,,a.b', ['a.b']].each do |wire|
        expect(schema.valid?({ 'n' => 'reading', 'v' => wire })).to be == false
      end
    end
  end

  it 'reports malformed string list enums and unsupported item keywords' do
    [nil, 'one', [], [false], ['one,two']].each do |enum|
      value = { 'type' => 'string_list_as_string', 'list_as_string_items' => { 'enum' => enum } }
      expect { exporter.generate(catalogue(value)) }.to raise_exception(ArgumentError, message: be =~ %r{reading/list_as_string_items/enum})
    end
    value = { 'type' => 'string_list_as_string', 'list_as_string_items' => { 'minimum' => 1 } }
    expect { exporter.generate(catalogue(value)) }.to raise_exception(ArgumentError, message: be =~ %r{reading/list_as_string_items/minimum})
  end

  it 'matches the dynamic-band pattern per item and accepts an empty list' do
    pattern = '^[0-9]{1,2}-[0-9]{1,2}-[0-9]{1,2}$'
    generated({ 'type' => 'string_list_as_string', 'list_as_string_items' => { 'pattern' => pattern } }) do |schema, _|
      ['', '1-1-12', '1-1-12,01-99-0'].each do |wire|
        expect(schema.valid?({ 'n' => 'reading', 'v' => wire })).to be == true
      end
      ['1-1', '123-1-2', ',1-1-12', '1-1-12,', '1-1-12,,1-3-5', 'x1-1-12', ['1-1-12']].each do |wire|
        expect(schema.valid?({ 'n' => 'reading', 'v' => wire })).to be == false
      end
    end
  end

  it 'scopes anchors, alternation and wildcard matches to each comma-delimited item' do
    patterns = ['^a.+b$', '^a[^x]+b$', '^a|b$', 'a.b', 'a', '^(a|b)+$', '^a{1,2}$', '^a*$', '^a,b$']
    wires = ['', 'a', 'abc', 'xxb', 'xax,aa', 'acb,aab', 'a,b', 'a,,b', 'aa,', ',']
    patterns.each do |pattern|
      generated({ 'type' => 'string_list_as_string', 'list_as_string_items' => { 'pattern' => pattern } }) do |schema, _|
        matcher = Regexp.new(pattern)
        wires.each do |wire|
          expect(schema.valid?({ 'n' => 'reading', 'v' => wire })).to be == wire.split(',', -1).all? { |s| matcher.match?(s) }
        end
      end
    end
  end

  it 'combines item patterns with enums and reports invalid patterns at the source keyword' do
    source = { 'type' => 'string_list_as_string', 'pattern' => '^a' }
    generated(source.merge('list_as_string_items' => { 'pattern' => '^..$', 'enum' => %w[ax b by] })) do |schema, _|
      expect(schema.valid?({ 'n' => 'reading', 'v' => 'ax,by' })).to be == true
      %w[ax,b ax,bz by].each { |wire| expect(schema.valid?({ 'n' => 'reading', 'v' => wire })).to be == false }
    end
    [42, '[', '(a)\\1', '(?=a)'].each do |pattern|
      value = source.merge('list_as_string_items' => { 'pattern' => pattern })
      expect { exporter.generate(catalogue(value)) }.to raise_exception(ArgumentError, message: be =~ %r{reading/list_as_string_items/pattern})
    end
  end

  it 'resolves local JSON pointers and does not translate data inside const or examples' do
    literal = { 'type' => 'a literal string', 'optional' => false, 'list_as_string_items' => [] }
    sub = { '$defs' => { 'literal' => { 'const' => literal } }, '$ref' => '#/$defs/literal', 'examples' => [literal] }
    generated({ 'type' => 'array', 'items' => { 'const' => literal }, 'contains' => { 'type' => 'literal' } }, types: { 'literal' => sub }) do |schema, _|
      expect(schema.valid?({ 'n' => 'reading', 'v' => [literal] })).to be == true
      expect(schema.valid?({ 'n' => 'reading', 'v' => [{}] })).to be == false
    end
    generated(sub) { |schema, _| expect(schema.valid?({ 'n' => 'reading', 'v' => literal })).to be == true }
  end

  it 'rejects unsupported version numbers and version 1 syntax with the source location' do
    [nil, 1, '2', 2.0, 3].each do |version|
      meta['sxl_scheme_version'] = version
      expect { catalogue({}) }.to raise_exception(RSMP::SXL::Processing::Error, message: be =~ /meta.sxl_scheme_version/)
    end
    meta['sxl_scheme_version'] = 2
    [{ 'type' => 'missing' }, { 'type' => 'array', 'items' => { 'field' => { 'type' => 'string' } } },
     'string', { 'values' => ['one'] }, { 'optional' => true }, { 'min' => 1 }].each do |value|
      expect { exporter.generate(catalogue(value)) }.to raise_exception(ArgumentError, message: be =~ %r{unit/alarms/A0001/arguments/reading})
    end
    expect { exporter.generate(catalogue({}, types: { 'timestamp' => {} })) }.to raise_exception(ArgumentError, message: be =~ %r{types/timestamp})
  end

  it 'checks the required distinct colors for both lamp alarms against Core and TLC' do
    %w[A0201 A0202].each do |code|
      alarm = RSMP::AlarmIssue.new('cId' => 'C1', 'aCId' => code, 'xACId' => '', 'aTs' => RSMP::Clock.to_s,
                                   'ack' => 'notAcknowledged', 'aS' => 'Active', 'sS' => 'notSuspended', 'cat' => 'D',
                                   'pri' => code == 'A0201' ? '2' : '3')
      { [] => true, %w[red green] => true, %w[red red] => false, ['blue'] => false, [1] => false, 'red' => false }.each do |colors, valid|
        alarm.attributes['rvs'] = [{ 'n' => 'colors', 'v' => colors }]
        expect(alarm.validate(core: '3.3.0', tlc: '1.3.0').valid?).to be == valid
      end
      [[], [{ 'n' => 'color', 'v' => 'red' }]].each do |returns|
        alarm.attributes['rvs'] = returns
        expect(alarm.validate(core: '3.3.0', tlc: '1.3.0').invalid?).to be == true
      end
    end
  end
end
