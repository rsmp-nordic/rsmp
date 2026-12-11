module RSMP
  # Class for matching a command
  class CommandMatcher < Matcher
    def match_code(item)
      return nil if @want['cCI'] && @want['cCI'] != item['cCI']
      return nil if @want['n'] && @want['n'] != item['n']

      true
    end

    def match_value?(item)
      if @want.key?('age')
        return false unless item['age'] == @want['age']
      elsif %w[undefined unknown].include?(item['age'])
        return true
      end
      matches_field?(item, 'v')
    end
  end
end
