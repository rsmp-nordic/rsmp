require 'json_schemer'
require 'pathname'

Encoding.default_external = Encoding::UTF_8

TLC_SCHEMAS = Hash.new do |schemas, version|
  path = File.expand_path("../../schemas/tlc/#{version}/rsmp.json", __dir__)
  schemas[version] = JSONSchemer.schema(Pathname.new(path))
end

def validate(message, version: '1.3.0')
  errors = TLC_SCHEMAS[version].validate(message).map { |e| [e['data_pointer'], e['type'], e['details']].compact }
  errors.empty? ? nil : errors.sort
end
