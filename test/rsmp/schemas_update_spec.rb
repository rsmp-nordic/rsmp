require 'rake'
require 'tmpdir'

load File.expand_path('../../Rakefile', __dir__)

describe 'schemas:update' do
  it 'retains the supported release baselines and refreshes every bundled version' do
    expect(RSMP::Schema.earliest_core_version).to be == '3.1.2'
    expect(RSMP::Schema.earliest_version(:tlc)).to be == '1.0.7'
    expect(RSMP::Schema.core_versions).to be == CORE_VERSIONS
    expect(RSMP::Schema.versions(:tlc)).to be == TLC_VERSIONS
    expect(RSMP::Schema.schema?(:core, '3.1.1')).to be == false
    %w[1.0.6 1.0.11 1.0.12].each { |version| expect(RSMP::Schema.schema?(:tlc, version)).to be == false }
  end

  it 'refreshes the vendored TLC draft from its pinned revision and verifies the source bytes' do
    version = '1.3.0'
    source = File.binread("schemas/tlc/#{version}/source/sxl.yaml")
    draft = JSON.parse(File.read('schemas/tlc_drafts.json')).fetch(version)
    ref = "#{draft.fetch('revision')}:schema/sxl.yaml"
    bytes = source
    reads = []
    mock(self).replace(:git_show!) do |repo, path|
      reads << [repo, path]
      bytes
    end
    expect(tlc_source('upstream', version)).to be == source
    expect(reads).to be == [['upstream', ref]]
    bytes = 'different source'
    expect { tlc_source('upstream', version) }.to raise_exception(RuntimeError, message: be =~ /pinned digest/)
  end

  it 'allows qualified Core 3.3 codes while preserving unrelated schema constraints' do
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'definitions.json')
      original = { 'status_code' => { 'allOf' => [{ 'pattern' => '^S' }, { 'type' => 'string' }] } }
      File.write(path, original.to_json)
      normalize_sxl_code_definitions(dir)
      output = File.read(path)
      pattern, type = JSON.parse(output).dig('status_code', 'allOf')
      expect(Regexp.new(pattern.fetch('pattern')).match?('road/plan/current')).to be == true
      expect(type).to be == { 'type' => 'string' }
      normalize_sxl_code_definitions(dir)
      expect(File.read(path)).to be == output
    end
  end

  it 'preserves other alarm constraints and applies the timestamp correction only once' do
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'alarm_acknowledge.json')
      original = { 'required' => %w[cId aTs], 'allOf' => [{ 'required' => ['aSp'] }] }
      File.write(path, original.to_json)
      normalize_alarm_acknowledgement_schema(dir)
      output = File.read(path)
      schema = JSON.parse(output)
      expect(schema['required']).to be == ['cId']
      expect(schema['allOf']).to be == [*original['allOf'], { 'if' => { 'required' => ['ack'] }, 'then' => { 'required' => ['aTs'] } }]
      normalize_alarm_acknowledgement_schema(dir)
      expect(File.read(path)).to be == output
    end
  end

  it 'requires a minimum core version in vendored TLC sources' do
    Dir.mktmpdir do |dir|
      source_path = File.join(dir, 'sxl.yaml')
      File.write(source_path, <<~YAML)
        meta:
          name: tlc
        objects: {}
      YAML

      expect do
        require_minimum_core_version!(source_path)
      end.to raise_exception(RuntimeError, message: be(:include?, 'Missing meta.minimum_core_version'))
    end
  end
end
