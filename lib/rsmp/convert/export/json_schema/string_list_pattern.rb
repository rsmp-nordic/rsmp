require 'regexp_parser'

module RSMP
  module Convert
    module Export
      module JSONSchema
        # Apply JSON Schema's regex search to each item of a comma-separated wire string.
        module StringListPattern
          def self.compile(pattern, path)
            unless pattern.is_a?(String) && JSONSchemer.schema({ 'format' => 'regex' }).valid?(pattern)
              raise ArgumentError, "#{path}: expected a regular expression"
            end

            parts = Regexp::Parser.parse(pattern).expressions.dup
            item = item_search(parts, path)
            "^(?:#{item}(?:,#{item})*)?$"
          rescue Regexp::Parser::Error => e
            raise ArgumentError, "#{path}: #{e.message}"
          end

          def self.item_search(parts, path)
            prefix = '[^,]*'
            suffix = '[^,]*'
            if parts.first&.token == :bol
              parts.shift
              prefix = ''
            end
            if parts.last&.token == :eol
              parts.pop
              suffix = ''
            end
            body = parts.map { |part| item_expression(part, path) }.join
            "#{prefix}(?:#{body})#{suffix}"
          end

          def self.item_expression(node, path)
            "#{item_atom(node, path)}#{node.quantifier}"
          end

          def self.item_atom(node, path)
            case node.type
            when :expression then node.map { |child| item_expression(child, path) }.join
            when :group then item_group(node, path)
            when :meta
              return '(?:(?!,).)' if node.token == :dot

              node.map { |branch| item_expression(branch, path) }.join('|')
            when :anchor then item_anchor(node, path)
            when :literal then node.text.gsub(',', '(?:(?!),)')
            when :set, :escape, :type, :property, :nonproperty
              "(?:(?!,)#{node.to_s(:base)})"
            else
              raise ArgumentError, "#{path}: unsupported item pattern construct #{node.text.inspect}"
            end
          end

          def self.item_group(node, path)
            unless %i[capture passive].include?(node.token)
              raise ArgumentError, "#{path}: unsupported group #{node.text.inspect}"
            end

            "(?:#{node.map { |child| item_expression(child, path) }.join})"
          end

          def self.item_anchor(node, path)
            case node.token
            when :bol then '(?<![^,])'
            when :eol then '(?=,|$)'
            when :word_boundary, :nonword_boundary then node.text
            else raise ArgumentError, "#{path}: unsupported anchor #{node.text.inspect}"
            end
          end
        end
      end
    end
  end
end
