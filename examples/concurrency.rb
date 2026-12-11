require 'rsmp'

Sync do |task|
  site = RSMP::Site.new(site_settings: { 'supervisors' => [] }, log_settings: { 'active' => false })
  site.start(parent: task)
  puts site.task.status
ensure
  site&.stop
end
