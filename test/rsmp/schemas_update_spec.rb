require 'rake'
require 'tmpdir'

load File.expand_path('../../Rakefile', __dir__)

describe 'schemas:update' do
  def git(repo, *)
    output, status = Open3.capture2e('git', '-C', repo, '-c', 'user.name=Schema Test',
                                     '-c', 'user.email=test@example.invalid', '-c', 'commit.gpgsign=false', *)
    raise output unless status.success?
  end

  it 'rejects a schema that refers to an absent sibling file' do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'rsmp.json'), { 'allOf' => [{ '$ref' => 'missing.json#/status' }] }.to_json)
      expect { verify_schema_files(dir, ['rsmp.json']) }.to raise_exception(RuntimeError, message: be =~ /missing.json/)
    end
  end

  it 'refreshes from paths with spaces and retains the entire prior tree when a later version fails' do
    Dir.mktmpdir do |work|
      repo = File.join(work, 'upstream with spaces')
      root = File.join(work, 'vendored schemas')
      FileUtils.mkdir_p([File.join(repo, 'schema'), root])
      git(repo, 'init', '-b', '3.1.2')
      FileUtils.cp_r('schemas/core/3.1.2/.', File.join(repo, 'schema'))
      git(repo, 'add', 'schema')
      git(repo, 'commit', '-m', 'Core schema')
      git(repo, 'checkout', '-b', '1.0.7')
      FileUtils.cp('schemas/tlc/1.0.7/source/sxl.yaml', File.join(repo, 'schema/sxl.yaml'))
      git(repo, 'add', 'schema/sxl.yaml')
      git(repo, 'commit', '-m', 'TLC source')
      refresh_schemas(root, repo, repo, core_versions: ['3.1.2'], tlc_versions: ['1.0.7'])
      expect(File.binread(File.join(root, 'tlc/1.0.7/source/sxl.yaml'))).to be == File.binread('schemas/tlc/1.0.7/source/sxl.yaml')
      index = File.join(root, 'tlc/1.0.7/sxl_index.json')
      expect(File.read(index)).to be == File.read('schemas/tlc/1.0.7/sxl_index.json')
      marker = File.join(root, 'core/3.1.2/marker')
      File.write(marker, 'original')
      expect do
        refresh_schemas(root, repo, repo, core_versions: ['3.1.2'], tlc_versions: %w[1.0.7 9.9.9])
      end.to raise_exception(RuntimeError, message: be =~ /9\.9\.9/)
      expect(File.read(marker)).to be == 'original'
      expect(File.read(index)).to be == File.read('schemas/tlc/1.0.7/sxl_index.json')
    end
  end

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

  it 'imports Core 3.3 schemas byte for byte from the source branch' do
    Dir.mktmpdir do |work|
      repo = File.join(work, 'upstream')
      source = File.join(repo, 'schema')
      FileUtils.mkdir_p(source)
      git(repo, 'init', '-b', '3.3.0')
      files = {
        'rsmp.json' => '{}',
        'core.json' => '{}',
        'alarm_acknowledge.json' => '{"required":["aTs"]}',
        'definitions.json' => '{"status_code":{"allOf":[{"pattern":"^S"}]}}'
      }
      files.each { |name, contents| File.binwrite(File.join(source, name), contents) }
      git(repo, 'add', 'schema')
      git(repo, 'commit', '-m', 'Core schema')

      stage_core_schema(work, repo, '3.3.0')
      files.each do |name, contents|
        expect(File.binread(File.join(work, 'core', '3.3.0', name))).to be == contents
      end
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
