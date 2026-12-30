module AzuCLI
  module TypeScript
    # The names of the generated client. azu names an operation and a schema after its Crystal type, with dots:
    # `Blog.Posts.ShowEndpoint`, `Blog.Posts.ShowResponse`. The app's own module says nothing and is left out.
    class Names
      IDENTIFIER = /\A[A-Za-z_$][A-Za-z0-9_$]*\z/

      # What the client's own code calls by name: a type of the app with one of these names would hide it.
      RESERVED = Set{"ApiError", "ValidationError", "ClientOptions", "RequestOptions", "Credential", "Call", "Array",
                     "Boolean", "Date", "Error", "Headers", "HeadersInit", "JSON", "Number", "Object", "Promise", "Record",
                     "RequestCredentials", "RequestInit", "Response", "String", "TypeError", "URL", "URLSearchParams"}

      getter root : String

      def initialize(@root : String)
        @types = Set(String).new
        @types << client
      end

      def client : String
        "#{root}Client"
      end

      # The name of a schema: `Blog.Posts.ShowResponse` is `PostsShowResponse`.
      def type(id : String) : String
        name = segments(id).join { |segment| upper(segment) }
        name = "#{name}Type" if RESERVED.includes?(name)
        unique(name.presence || "Schema", @types)
      end

      # The group and the method of an operation: `Blog.Admin.Posts.ShowEndpoint` is `{"adminPosts", "show"}`, and an
      # endpoint outside any namespace has no group.
      def operation(id : String) : {String?, String}
        *namespace, name = segments(id)
        {namespace.empty? ? nil : lower(namespace.join { |segment| upper(segment) }), lower(name.sub(/Endpoint(?=\d*\z)/, "").presence || name)}
      end

      # *name*, or the first of *name2*, *name3*... that is not in *taken*, which gets it.
      def unique(name : String, taken : Set(String)) : String
        candidate = name
        number = 1
        until taken.add?(candidate)
          number += 1
          candidate = "#{name}#{number}"
        end
        candidate
      end

      # A property name, quoted when it has to be.
      def self.key(name : String) : String
        name.matches?(IDENTIFIER) ? name : name.to_json
      end

      # `input.title`, or `input["my-title"]`.
      def self.access(object : String, name : String) : String
        name.matches?(IDENTIFIER) ? "#{object}.#{name}" : "#{object}[#{name.to_json}]"
      end

      private def segments(id : String) : Array(String)
        segments = id.split(/[^A-Za-z0-9_]+/, remove_empty: true)
        segments.shift if segments.size > 1 && segments.first == root
        segments
      end

      private def upper(name : String) : String
        name = "_#{name}" if name.starts_with?(/[0-9]/)
        name.camelcase
      end

      # `ShowDraft` is `showDraft`, `APIKeys` is `apiKeys`.
      def lower(name : String) : String
        name.sub(/\A(?:[A-Z]+(?=[A-Z][a-z])|[A-Z]+)/, &.downcase)
      end
    end
  end
end
