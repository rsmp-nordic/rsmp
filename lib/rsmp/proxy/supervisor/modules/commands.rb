module RSMP
  class SupervisorProxy < Proxy
    module Modules
      # Command request handling
      module Commands
        def simplify_command_requests(arg)
          sorted = {}
          arg.each do |item|
            sorted[item['cCI']] ||= {}
            sorted[item['cCI']][item['n']] = item['v']
          end
          sorted
        end

        def build_command_rvs(args)
          args.map do |item|
            item = item.dup.merge('age' => 'recent')
            item.delete 'cO'
            item
          end
        end

        def command_catalogue_item(command_code)
          accepted_sxls.each do |sxl|
            item = command_catalogue_match(sxl, command_code)
            return item if item
          end
          nil
        end

        def command_catalogue_match(sxl, command_code)
          version = RSMP::Schema.sanitize_version(sxl['version'].to_s)
          catalogue = RSMP::Schema.sxl_catalogue(sxl['name'], version, :commands)
          prefix = RSMP::Schema.sxl_prefix(sxl['name'], version, lenient: true)
          lookup_catalogue_command(catalogue, command_code, prefix)
        end

        def lookup_catalogue_command(catalogue, command_code, prefix)
          unprefixed = prefix && command_code.start_with?(prefix) ? command_code[prefix.length..] : command_code
          catalogue[command_code] || catalogue[command_code.to_sym] ||
            catalogue[unprefixed] || catalogue[unprefixed.to_sym]
        end

        def required_command_argument_names(command_code)
          item = command_catalogue_item command_code
          return [] unless item

          RSMP::Schema.argument_names(item['required'])
        end

        def check_required_command_arguments(message)
          return unless core_3_3_0_or_newer?

          command_codes(message).each do |command_code|
            provided = message.attributes['arg'].select { |item| item['cCI'] == command_code }.map { |item| item['n'] }
            missing = required_command_argument_names(command_code) - provided
            next if missing.empty?

            raise MissingAttribute, "Missing required command argument(s) #{missing.join(', ')} for #{command_code}"
          end
        end

        def mark_command_unknown(rvs, command_code)
          rvs.each do |item|
            next unless item['cCI'] == command_code

            item['age'] = 'unknown'
            item['v'] = nil
          end
        end

        def mark_commands_undefined(rvs)
          rvs.each do |item|
            item['age'] = 'undefined'
            item['v'] = nil
          end
        end

        def command_component(component_id)
          @site.find_component(component_id)
        rescue UnknownComponent
          nil
        end

        def execute_commands(message, component, commands, rvs)
          unless component
            log "Unknown command target #{message.attributes['cId']}", message: message, level: :warning
            return mark_commands_undefined(rvs)
          end

          commands.each_pair do |command_code, arg|
            actions = []
            component.handle_command(command_code, arg) { |action| actions << action }
            yield actions
          rescue PeerMessageError, Async::TimeoutError => e
            raise unless core_3_3_0_or_newer? || e.is_a?(UnknownCommand)

            log e.to_s, message: message, level: :warning
            mark_command_unknown rvs, command_code
          end
          log "Received #{message.type}", message: message, level: :log
        rescue UnknownComponent
          mark_commands_undefined(rvs)
        end

        def process_command_request(message)
          return reject_multiple_command_codes(message) if core_3_3_0_or_newer? && multiple_command_codes?(message)

          check_required_command_arguments message
          component = command_component(message.attributes['cId'])
          commands = simplify_command_requests(message.attributes['arg'])
          if core_3_3_0_or_newer?
            acceptance = accept_command_request(message, component, commands)
            return acceptance if acceptance.failure?
          end
          run_command_request(message, component, commands)
        end

        def accept_command_request(message, component, commands)
          commands.each { |code, arguments| component&.validate_command(code, arguments) }
          acknowledge(message)
        end

        def run_command_request(message, component, commands)
          rvs = build_command_rvs(message.attributes['arg'])
          after_response = []
          begin
            execute_commands(message, component, commands, rvs) { |actions| after_response.concat(actions) }
          rescue StandardError => e
            raise if !core_3_3_0_or_newer? || e.is_a?(PeerMessageError)

            commands.each_key { |code| mark_command_unknown(rvs, code) }
            send_command_response(message, rvs)
            raise
          end
          delivery = send_command_response(message, rvs)
          finish_command_actions(after_response) if delivery.success? && delivery.value!.sent?
          delivery
        end

        def finish_command_actions(actions)
          actions.each(&:call)
        rescue PeerMessageError => e
          raise Error, "Post-response command action failed: #{e.message}"
        end

        def send_command_response(message, rvs)
          response = CommandResponse.new({
                                           'cId' => message.attributes['cId'],
                                           'cTS' => clock.to_s,
                                           'rvs' => rvs
                                         })
          apply_nts_message_attributes response
          acknowledge message unless core_3_3_0_or_newer?
          send_generated_message response
        end
      end
    end
  end
end
