require 'open3'
require 'rbconfig'

describe 'README examples' do
  { 'site_configuration' => 'RN+SI0001', 'concurrency' => 'running',
    'archive_and_logging' => 'Supervisor configured' }.each do |name, output|
    it "runs examples/#{name}.rb" do
      path = File.expand_path("../../examples/#{name}.rb", __dir__)
      stdout, stderr, status = Open3.capture3(RbConfig.ruby, path)
      expect([status.exitstatus, stderr.lines.grep(/Error/)]).to be == [0, []]
      expect(stdout).to be(:include?, output)
    end
  end
end
