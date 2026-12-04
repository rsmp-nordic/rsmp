require 'rake'
require 'tmpdir'

load File.expand_path('../../Rakefile', __dir__)

describe 'schemas:update' do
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
