require 'rsmp'

settings = {
  'site_id' => 'RN+SI0001',
  'supervisors' => [{ 'ip' => '127.0.0.1', 'port' => 12_111 }]
}
site = RSMP::Site.new(site_settings: settings, log_settings: { 'json' => true })
puts site.site_id
