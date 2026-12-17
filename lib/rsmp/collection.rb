module RSMP
  # Immutable snapshot returned by a completed collector.
  Collection = Data.define(:messages, :reached, :matcher_status) do
    def initialize(messages:, reached: [], matcher_status: {})
      evidence = { messages: messages, reached: reached, matcher_status: matcher_status }
      super(**Ractor.make_shareable(evidence, copy: true))
    end
  end
end
