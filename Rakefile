require 'bundler/gem_tasks'
require 'digest'
require 'fileutils'
require 'json'
require 'open3'
require 'tmpdir'
require 'yaml'

require_relative 'lib/rsmp/convert/import/yaml'
require_relative 'lib/rsmp/convert/export/json_schema'

task :test do
  sh 'bundle exec sus'
end

CORE_VERSIONS = %w[3.1.2 3.1.3 3.1.4 3.1.5 3.2.0 3.2.1 3.2.2 3.3.0].freeze
TLC_VERSIONS  = %w[1.0.7 1.0.8 1.0.9 1.0.10 1.0.13 1.0.14 1.0.15 1.1.0 1.2.0 1.2.1 1.3.0].freeze

def git_show!(repo_path, ref)
  output, status = Open3.capture2e('git', '-C', repo_path, 'show', ref)
  raise "Could not read #{ref} from #{repo_path}:\n#{output}" unless status.success?

  output
end

def tlc_source(repo, version)
  draft = JSON.parse(File.read(File.join(__dir__, 'schemas/tlc_drafts.json')))[version]
  revision = draft ? draft.fetch('revision') : "refs/heads/#{version}"
  source = git_show!(repo, "#{revision}:schema/sxl.yaml")
  if draft && Digest::SHA256.hexdigest(source) != draft.fetch('sha256')
    raise "TLC #{version} source differs from the pinned digest"
  end

  source
end

def require_minimum_core_version!(source_path)
  yaml = YAML.load_file(source_path)
  minimum_core_version = yaml.dig('meta', 'minimum_core_version')
  return unless minimum_core_version.nil? || minimum_core_version.to_s.empty?

  raise "Missing meta.minimum_core_version in #{source_path}"
end

def normalize_alarm_acknowledgement_schema(directory)
  path = File.join(directory, 'alarm_acknowledge.json')
  schema = JSON.parse(File.read(path))
  return unless schema.fetch('required').delete('aTs')

  # The site timestamps the acknowledgement report. The supervisor request has no alarm state.
  (schema['allOf'] ||= []) << { 'if' => { 'required' => ['ack'] }, 'then' => { 'required' => ['aTs'] } }
  File.write(path, "#{JSON.pretty_generate(schema)}\n")
end

def normalize_sxl_code_definitions(directory)
  path = File.join(directory, 'definitions.json')
  schema = JSON.parse(File.read(path))
  pattern = '^[A-Za-z0-9_-]+(?:/[A-Za-z0-9_-]+)*$'
  changed = false
  { 'command_code' => '^M', 'status_code' => '^S', 'alarm_code' => '^A' }.each_pair do |key, legacy_pattern|
    constraint = schema.dig(key, 'allOf')&.find { |entry| entry['pattern'] == legacy_pattern }
    next unless constraint

    constraint['pattern'] = pattern
    changed = true
  end
  File.write(path, "#{JSON.pretty_generate(schema)}\n") if changed
end

def normalize_core_schema(directory, version)
  normalize_alarm_acknowledgement_schema(directory)
  normalize_sxl_code_definitions(directory) if version == '3.3.0'
end

def stage_core_schema(root, repo, version)
  target = File.join(root, 'core', version)
  FileUtils.rm_rf(target)
  FileUtils.mkdir_p(target)
  archive = ['git', '-C', repo, 'archive', "refs/heads/#{version}:schema"]
  statuses = Open3.pipeline(archive, ['tar', '-xf', '-', '-C', target])
  raise "Could not extract Core #{version} from #{repo}" unless statuses.all?(&:success?)

  normalize_core_schema(target, version)
  verify_schema_files(target, %w[rsmp.json core.json definitions.json])
end

def stage_tlc_schema(root, repo, version)
  target = File.join(root, 'tlc', version)
  FileUtils.rm_rf(target)
  source = File.join(target, 'source', 'sxl.yaml')
  FileUtils.mkdir_p(File.dirname(source))
  File.write(source, tlc_source(repo, version))
  require_minimum_core_version!(source)
  sxl = RSMP::Convert::Import::YAML.read(source)
  RSMP::Convert::Export::JSONSchema.write(sxl, target, core_root: File.join(root, 'core'))
  verify_schema_files(target, %w[rsmp.json sxl_index.json defs/definitions.json])
end

def verify_schema_files(directory, expected)
  missing = expected.reject { |name| File.file?(File.join(directory, name)) }
  raise "Missing schema files in #{directory}: #{missing.join(', ')}" unless missing.empty?

  Dir.glob(File.join(directory, '**/*.json')).each do |path|
    verify_schema_references(JSON.parse(File.read(path)), File.dirname(path))
  end
end

def verify_schema_references(value, directory)
  case value
  when Hash
    ref = value['$ref'].to_s.split('#', 2).first
    if ref && !ref.empty? && !ref.match?(/\A[a-z]+:/i) && !File.file?(File.expand_path(ref, directory))
      raise "Missing schema reference #{ref} in #{directory}"
    end

    value.each_value { |child| verify_schema_references(child, directory) }
  when Array
    value.each { |child| verify_schema_references(child, directory) }
  end
end

def refresh_schemas(root, core_repo, tlc_repo, core_versions: CORE_VERSIONS, tlc_versions: TLC_VERSIONS)
  Dir.mktmpdir('.schema-refresh-', File.dirname(root)) do |work|
    staged = File.join(work, 'staged')
    backup = File.join(work, 'previous')
    FileUtils.cp_r(root, staged)
    core_versions.each { |version| stage_core_schema(staged, core_repo, version) }
    tlc_versions.each { |version| stage_tlc_schema(staged, tlc_repo, version) }
    File.rename(root, backup)
    begin
      File.rename(staged, root)
    ensure
      File.rename(backup, root) unless File.exist?(root)
    end
  end
end

# Update vendored schemas from source repos.
# Usage: rake schemas:update[/path/to/rsmp_core,/path/to/rsmp_sxl_traffic_lights]
# Defaults to sibling directories ../rsmp_core and ../rsmp_sxl_traffic_lights.
#
# NOTE: The source repos must have the version branches up to date locally.
# If the remote has been updated, fetch first:
#   git -C ../rsmp_core fetch
#   git -C ../rsmp_sxl_traffic_lights fetch
namespace :schemas do
  task :update, [:core_path, :tlc_path] do |_t, args|
    core_path = File.expand_path(args[:core_path] || '../rsmp_core')
    tlc_path  = File.expand_path(args[:tlc_path]  || '../rsmp_sxl_traffic_lights')

    refresh_schemas(File.expand_path('schemas', __dir__), core_path, tlc_path)
  end
end

task default: :test
