require 'rsmp'
require 'stringio'
require 'tmpdir'

describe RSMP::Logger do
  it 'preserves archived text and renders supplied timestamps in UTC' do
    time = Time.new(2025, 1, 1, 0, 30, 0, '+01:00')
    node = RSMP::Site.new(log_settings: { 'active' => false, 'style' => false })
    node.log('example', timestamp: time)
    expect(node.archive.items.first[:timestamp]).to be_equal(time)
    expect(node.archive.strings).to be == ['example']
    expect(node.logger.dump(node.archive)).to be(:include?, '2024-12-31T23:30:00.000Z')
    expect(time.utc_offset).to be == 3600
  end

  it 'closes owned log files and leaves supplied streams open' do
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'rsmp.log')
      logger = subject.new('path' => path, 'style' => false)
      logger.output(:info, 'example')
      2.times { logger.close }
      expect(File.read(path)).to be == "example\n"
      expect { logger.output(:info, 'closed') }.to raise_exception(IOError)
      stream = StringIO.new
      logger = subject.new('stream' => stream, 'path' => path, 'style' => false)
      logger.close
      logger.output(:info, 'open')
      expect(stream.string).to be == "open\n"
    end
  end
end
