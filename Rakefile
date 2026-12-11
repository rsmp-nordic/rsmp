# Rake task.
# Most tasks are defined in the rsmp/rakelib/*.rake files, which are loaded automatically.

require 'bundler/gem_tasks'

task :test do
  sh 'bundle exec sus'
end

task default: :test
