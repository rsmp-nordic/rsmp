def render_readme_examples(readme)
  examples = Dir['examples/*.rb']
  included = []
  block = /^<!-- example: (.+) -->\n```ruby\n(?:^(?!```).*\n)*^```$/
  rendered = readme.gsub(block) do
    path = Regexp.last_match(1)
    raise "Unknown README example: #{path}" unless examples.include?(path)

    included << path
    source = File.read(path, encoding: 'UTF-8', universal_newline: true)
    raise "Missing final newline in #{path}" unless source.end_with?("\n")

    "<!-- example: #{path} -->\n```ruby\n#{source}```"
  end
  missing = examples - included
  raise "Missing README example block: #{missing.join(', ')}" unless missing.empty?

  rendered
end

namespace :readme do
  desc 'Copy the runnable examples into their marked README code blocks'
  task :update do
    readme = File.read('README.md', encoding: 'UTF-8', universal_newline: true)
    rendered = render_readme_examples(readme)
    File.write('README.md', rendered, encoding: 'UTF-8') unless rendered == readme
  end

  desc 'Check that the README examples match their source files'
  task :check do
    readme = File.read('README.md', encoding: 'UTF-8', universal_newline: true)
    abort 'Stale README examples. Run bundle exec rake readme:update.' unless render_readme_examples(readme) == readme
  end
end
