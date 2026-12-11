module RSMP
  # Match a specific status
  class StatusMatcher < Matcher
    def match_code(item)
      return nil if @want['sCI'] && @want['sCI'] != item['sCI']
      return nil if @want['cO'] && @want['cO'] != item['cO']
      return nil if @want['n'] && @want['n'] != item['n']

      true
    end

    def match_value?(item)
      return false if @want['q'] && @want['q'] != item['q']

      matches_field?(item, 's')
    end
  end
end
