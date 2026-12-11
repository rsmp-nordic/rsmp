require 'digest'

module RSMP
  module Convert
    module Export
      # Converts SXL definitions to JSON Schema files.
      module JSONSchema
        GUARDS_JSON = {
          '$schema' => 'https://json-schema.org/draft/2020-12/schema',
          '$defs' => {
            'q_unknown_or_undefined' => {
              'allOf' => [
                { 'required' => ['q'] },
                { 'properties' => { 'q' => { 'enum' => %w[undefined unknown] } } }
              ]
            },
            'age_unknown_or_undefined' => {
              'allOf' => [
                { 'required' => ['age'] },
                { 'properties' => { 'age' => { 'enum' => %w[undefined unknown] } } }
              ]
            }
          }
        }.freeze

        def self.item_filename(code)
          return "#{code}.json" if code.match?(/\A[ASM]\d{1,12}\z/)

          "item-#{Digest::SHA256.hexdigest(code)}.json"
        end

        # convert alarms to json schema
        def self.output_alarms(out, items)
          codes = items.keys.sort
          json = {
            '$schema' => 'https://json-schema.org/draft/2020-12/schema',
            'properties' => { 'aCId' => { 'enum' => codes } }
          }
          json['allOf'] = codes.map { |code| alarm_rule(code, items.fetch(code)) } unless codes.empty?
          out['alarms/alarms.json'] = output_json json
          items.each_pair { |key, item| output_alarm out, key, item }
        end

        def self.alarm_rule(code, alarm)
          returns = if alarm.fetch('arguments', {}).empty?
                      { 'maxItems' => 0 }
                    else
                      { 'items' => { '$ref' => item_filename(code) } }
                    end
          if alarm[:required]&.any?
            returns['allOf'] = alarm[:required].map do |name|
              { 'contains' => { 'required' => ['n'], 'properties' => { 'n' => { 'const' => name } } } }
            end
          end
          {
            'if' => { 'required' => ['aCId'], 'properties' => { 'aCId' => { 'const' => code } } },
            'then' => { 'properties' => { 'rvs' => returns } }
          }
        end

        # convert an alarm to json schema
        def self.output_alarm(out, key, item)
          json = build_item item
          out["alarms/#{item_filename(key)}"] = output_json json
        end

        # convert statuses to json schema
        def self.output_statuses(out, items)
          out['defs/guards.json'] ||= output_json(GUARDS_JSON)

          list = [{ 'properties' => { 'sCI' => { 'enum' => items.keys.sort } } }]
          items.keys.sort.each do |key|
            list << {
              'if' => { 'required' => ['sCI'], 'properties' => { 'sCI' => { 'const' => key } } },
              'then' => { '$ref' => item_filename(key) }
            }
          end
          json = {
            '$schema' => 'https://json-schema.org/draft/2020-12/schema',
            'properties' => { 'sS' => { 'items' => { 'allOf' => list } } }
          }
          out['statuses/statuses.json'] = output_json json
          items.each_pair { |key, item| output_status out, key, item }
        end

        # convert a status to json schema
        def self.output_status(out, key, item)
          json = build_item item, property_key: 's', guard: 'q_unknown_or_undefined'
          out["statuses/#{item_filename(key)}"] = output_json json
        end

        # convert commands to json schema
        def self.output_commands(out, items)
          out['defs/guards.json'] ||= output_json(GUARDS_JSON)
          out['commands/commands.json'] = output_json commands_schema(items)
          out['commands/command_requests.json'] = output_json command_requests_schema(items)
          out['commands/command_responses.json'] = output_json command_responses_schema

          items.each_pair { |key, item| output_command out, key, item }
        end

        def self.commands_schema(items)
          list = [{ 'properties' => { 'cCI' => { 'enum' => items.keys.sort } } }]
          items.keys.sort.each do |key|
            list << {
              'if' => { 'required' => ['cCI'], 'properties' => { 'cCI' => { 'const' => key } } },
              'then' => { '$ref' => item_filename(key) }
            }
          end
          {
            '$schema' => 'https://json-schema.org/draft/2020-12/schema',
            'items' => { 'allOf' => list }
          }
        end

        def self.command_requests_schema(items)
          {
            '$schema' => 'https://json-schema.org/draft/2020-12/schema',
            'properties' => { 'arg' => command_request_arg_schema(items) }
          }
        end

        def self.command_responses_schema
          {
            '$schema' => 'https://json-schema.org/draft/2020-12/schema',
            'properties' => { 'rvs' => { '$ref' => 'commands.json' } }
          }
        end

        def self.command_request_arg_schema(items)
          schema = { '$ref' => 'commands.json' }
          required_rules = command_required_argument_rules(items)
          return schema if required_rules.empty?

          { 'allOf' => [schema] + required_rules }
        end

        def self.command_required_argument_rules(items)
          items.keys.sort.filter_map do |key|
            required = required_argument_names(items[key])
            next if required.empty?

            {
              'if' => {
                'contains' => {
                  'required' => ['cCI'],
                  'properties' => { 'cCI' => { 'const' => key } }
                }
              },
              'then' => {
                'allOf' => required.map { |name| command_argument_contains_rule(key, name) }
              }
            }
          end
        end

        def self.command_argument_contains_rule(command_code, name)
          {
            'contains' => {
              'required' => %w[cCI n],
              'properties' => {
                'cCI' => { 'const' => command_code },
                'n' => { 'const' => name }
              }
            }
          }
        end

        def self.required_argument_names(item)
          return item[:required] if item.key?(:required)

          (item['arguments'] || {}).reject { |_name, argument| argument['optional'] == true }.keys.sort
        end

        # convert a command to json schema
        def self.output_command(out, key, item)
          json = build_item item, guard: 'age_unknown_or_undefined'
          json['properties'] ||= {}
          json['properties']['cO'] = { 'const' => item['command'] }
          out["commands/#{item_filename(key)}"] = output_json json
        end

        # output the json schema root
        def self.output_root(out, meta)
          json = {
            '$schema' => 'https://json-schema.org/draft/2020-12/schema',
            'name' => meta['name'],
            'description' => meta['description'],
            'version' => meta['version'],
            'allOf' => root_type_rules
          }
          json['sxl_scheme_version'] = meta['sxl_scheme_version'] if meta.key?('sxl_scheme_version')
          json['prefix'] = meta['prefix'] if meta['prefix']
          json['minimum_core_version'] = meta['minimum_core_version'] if meta['minimum_core_version']
          out['rsmp.json'] = output_json json
        end

        def self.root_type_rules
          [
            {
              'if' => { 'required' => ['type'], 'properties' => { 'type' => { 'const' => 'CommandRequest' } } },
              'then' => { '$ref' => 'commands/command_requests.json' }
            },
            {
              'if' => { 'required' => ['type'], 'properties' => { 'type' => { 'const' => 'CommandResponse' } } },
              'then' => { '$ref' => 'commands/command_responses.json' }
            },
            {
              'if' => {
                'required' => ['type'],
                'properties' => {
                  'type' => { 'enum' => %w[StatusRequest StatusResponse StatusSubscribe StatusUnsubscribe
                                           StatusUpdate] }
                }
              },
              'then' => { '$ref' => 'statuses/statuses.json' }
            },
            {
              'if' => { 'required' => ['type'], 'properties' => { 'type' => { 'const' => 'Alarm' } } },
              'then' => { '$ref' => 'alarms/alarms.json' }
            }
          ]
        end
      end
    end
  end
end
