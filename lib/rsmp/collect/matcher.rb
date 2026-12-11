module RSMP
  # Class that matches a single status or command item
  class Matcher
    attr_reader :want, :got, :message

    def initialize(want)
      @want = want
      @got = nil
      @message = nil
    end

    # Are we done, i.e. did the last checked item match
    def done?
      @got != nil
    end

    # Check an item and set @done to true if it matches
    # Store the item and corresponding message if there's a positive or negative match
    def perform_match(item, _message, block)
      matched = match item
      if !matched.nil? && block
        status = block.call(nil, item)
        matched = status if [true, false].include?(status)
      end
      matched
    end

    def keep(message, item)
      @message = message
      @got = item
    end

    def forget
      @message = nil
      @got = nil
    end

    def match_code(_item); end

    def match(item)
      return unless match_code(item)

      match_value?(item)
    end

    def regex_match?(got, want)
      return got =~ want if got.is_a?(String)
      return got.any? { |item| item.is_a?(String) && item =~ want } if got.is_a?(Array)

      false
    end

    private

    def matches_field?(item, key)
      return true unless @want.key?(key)

      expected = @want[key]
      expected.is_a?(Regexp) ? !!regex_match?(item[key], expected) : item[key] == expected
    end
  end
end
