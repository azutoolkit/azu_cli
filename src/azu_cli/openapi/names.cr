module AzuCLI
  module OpenAPI
    # A specification is input: every name in it that becomes a file path or Crystal code is checked here first,
    # and a text that becomes a comment is reduced to one line. Generation stops at the first name it refuses,
    # before anything is written for it.
    module Names
      class Invalid < Exception
      end

      CONSTANT   = /\A[A-Za-z][A-Za-z0-9_]*\z/
      IDENTIFIER = /\A[A-Za-z_][A-Za-z0-9_]*\z/

      # A schema or resource name: it becomes a type name and a file or directory name.
      def self.constant(name : String, what : String) : String
        return name if name.matches?(CONSTANT)
        raise Invalid.new("#{what} #{name.inspect} cannot be generated: use letters, digits and underscores, starting with a letter")
      end

      # A property, parameter or action name: it becomes a method or an instance variable.
      def self.identifier(name : String, what : String) : String
        return name if name.matches?(IDENTIFIER)
        raise Invalid.new("#{what} #{name.inspect} cannot be generated: use letters, digits and underscores, not starting with a digit")
      end

      # A description or summary as the text of a one-line `#` comment.
      def self.comment(text : String) : String
        text.gsub(/[[:cntrl:]  ]+/, " ").strip
      end
    end
  end
end
