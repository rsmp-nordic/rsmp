require 'open3'
require 'rbconfig'

describe 'README examples' do
  let(:readme) { File.read(File.expand_path('../../README.md', __dir__), encoding: 'UTF-8') }

  { 'Site configuration' => 'RN+SI0001', 'Concurrency' => 'running',
    'Archive and Logging' => 'Supervisor configured' }.each do |section, output|
    it "runs the #{section} example" do
      body = readme.split("### #{section}\n", 2).fetch(1)
      example = body.match(/^```ruby\n(.+?)^```$/m)[1]
      stdout, stderr, status = Open3.capture3(RbConfig.ruby, '-e', example)
      expect([status.exitstatus, stderr.lines.grep(/Error/)]).to be == [0, []]
      expect(stdout).to be(:include?, output)
    end
  end
end
