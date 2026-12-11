require 'rsmp'

archive = RSMP::Archive.new
logger = RSMP::Logger.new('active' => false, 'author' => true)
site = RSMP::Site.new(archive: archive, logger: logger)
supervisor = RSMP::Supervisor.new(archive: archive, logger: logger)
site.log('Site configured')
supervisor.log('Supervisor configured')
puts logger.dump(archive)
