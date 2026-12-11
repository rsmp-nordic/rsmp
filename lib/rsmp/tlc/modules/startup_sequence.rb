module RSMP
  module TLC
    module Modules
      # Startup sequence management
      module StartupSequence
        def startup_state
          @startup_sequence.current_state
        end

        def initiate_startup_sequence
          log 'Initiating startup sequence', level: :info
          @startup_sequence.start
        end

        def end_startup_sequence
          @startup_sequence.stop
        end

        def update_startup_sequence(mode)
          return if mode == @functional_position

          mode == 'NormalControl' ? initiate_startup_sequence : end_startup_sequence
        end
      end
    end
  end
end
