module RSMP
  module TLC
    module Modules
      # Credentials depend on the command and on the component implementing it.
      module CommandValidation
        def validate_command(code, arguments)
          return if code == 'M0022' || !respond_to?("handle_#{code.downcase}")

          case code
          when 'M0103' then node.verify_security_code(security_level(arguments), arguments['oldSecurityCode'])
          when 'M0104' then node.verify_security_code(1, arguments['securityCode'])
          else node.verify_security_code(2, arguments['securityCode'])
          end
        end
      end
    end
  end
end
