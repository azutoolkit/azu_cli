require "./app_wiring"
require "./resource"

module AzuCLI
  module Generate
    # `azu generate policy Post update destroy [--owner user_id]`: an `Azu::Policy` for one model. Every question
    # answers no until its rule is written; with an owner column, yes to the person the record belongs to.
    #
    #   src/policies/post_policy.cr
    #   spec/policies/post_policy_spec.cr
    #   src/middleware/session_principal.cr   (once, in a project with `azu generate auth`)
    class Policy < AppFiles
      QUESTIONS         = %w[show update destroy]
      QUESTION          = /\A[a-z][a-z0-9_]*\z/
      RESERVED          = %w[agent human role permission] + Field::RESERVED
      AUTHENTICATION    = "src/middleware/authentication.cr"
      SESSION_PRINCIPAL = "src/middleware/session_principal.cr"

      getter model : String
      getter snake_case_name : String
      getter questions : Array(String)
      getter owner : String?
      # The arguments of the model's constructor, by name; nil when they cannot be told.
      getter arguments : Hash(String, String)?

      def initialize(name : String, questions : Array(String), app_module : String, @owner : String? = nil, root : String = ".")
        super(app_module)
        base = name.underscore.chomp("_policy").presence || raise ArgumentError.new("Name the policy after its model, for example `Post`")
        @snake_case_name = base
        @model = base.camelcase
        @questions = (questions.empty? ? QUESTIONS : questions).map(&.chomp('?')).uniq!
        @questions.each do |question|
          raise ArgumentError.new("#{question.inspect} is not a question: lower case letters, digits and underscores, starting with a letter") unless question.matches?(QUESTION)
          raise ArgumentError.new("#{question} cannot be a question: it is a Crystal keyword or a method every policy has") if RESERVED.includes?(question) || (@owner && question == "owner")
        end
        source = model_source(root) || raise ArgumentError.new("There is no model #{@model} in src/models: generate it first (azu generate model #{@model} ...)")
        if column = @owner
          raise ArgumentError.new("#{@model} has no `#{column}`: --owner names the column with the id of the person a record belongs to") unless column.matches?(QUESTION) && source.matches?(/^\s*(?:property|getter)[?!]?\s+#{column}\s*:/m)
        end
        @arguments = constructor(source)
      end

      def class_name : String
        "#{model}Policy"
      end

      def files : Hash(String, String)
        {
          "src/policies/#{snake_case_name}_policy.cr"       => policy_source,
          "spec/policies/#{snake_case_name}_policy_spec.cr" => spec_source,
        }
      end

      # Whether the project signs people in with `azu generate auth`, whose user is not an azu principal by itself.
      def self.session_users?(root : String = ".") : Bool
        path = File.join(root, AUTHENTICATION)
        File.exists?(path) && File.read(path).includes?("def current_user : User?")
      end

      protected def wire(wiring : AppWiring) : Nil
        wiring.require_directory("policies", before: %w[requests validators services endpoints])
        wiring.file(SESSION_PRINCIPAL, Policy.session_principal_source(app_module)) if Policy.session_users?(wiring.root)
      end

      def policy_source : String
        String.build do |io|
          io << "module " << app_module << '\n'
          io << "  # Who may do what with one " << words(snake_case_name) << ". An endpoint asks:\n  #\n"
          io << "  #   authorize " << variable << ", " << class_name << ", :" << questions.first << "?   # 403 unless the answer is yes\n"
          io << "  #   allowed?(" << variable << ", " << class_name << ", :" << questions.first << "?)   # the answer itself\n  #\n"
          io << "  # `principal` asks and `record` is the " << words(snake_case_name) << ". There are also `role?(:admin)`, and `agent?` and\n"
          io << "  # `human?`, which tell an AI agent from a person.\n"
          io << "  struct " << class_name << "\n    include Azu::Policy(::" << model << ")\n"
          questions.each do |question|
            io << "\n    def " << question << "? : Bool\n"
            io << (owner ? "      owner?\n" : "      false # nobody, until the rule is written here\n")
            io << "    end\n"
          end
          if column = owner
            io << "\n    # The person the record belongs to. An agent has an id of its own, so it is never the owner.\n"
            io << "    private def owner? : Bool\n      human? && record." << column << ".to_s == principal.id\n    end\n"
          end
          io << "  end\nend\n"
        end
      end

      def spec_source : String
        String.build do |io|
          io << "require \"../spec_helper\"\n\ndescribe " << app_module << "::" << class_name << " do\n"
          if record = record_source
            questions.each_with_index do |question, index|
              io << '\n' unless index.zero?
              spec_for(io, question, record)
            end
          else
            questions.each do |question|
              io << "  pending \"says who may " << words(question) << "\"\n"
            end
          end
          io << "end\n"
        end
      end

      private def spec_for(io : IO, question : String, record : String) : Nil
        policy = "#{app_module}::#{class_name}.new(%s, record).#{question}?"
        if owner
          io << "  it \"lets the owner " << words(question) << ", and nobody else\" do\n    record = " << record << '\n'
          io << "    " << policy % %(Azu::Auth::Identity.new("1")) << ".should be_true\n"
          io << "    " << policy % %(Azu::Auth::Identity.new("2")) << ".should be_false\n"
          io << "    " << policy % %(Azu::Auth::Agent.new("1")) << ".should be_false\n"
        else
          io << "  it \"lets nobody " << words(question) << " until the rule is written\" do\n    record = " << record << '\n'
          io << "    " << policy % %(Azu::Auth::Identity.new("1")) << ".should be_false\n"
        end
        io << "  end\n"
      end

      def self.session_principal_source(app_module : String) : String
        <<-CRYSTAL
          module #{app_module}
            # Makes the signed-in user the principal of an endpoint, so that `authorize` and `allowed?` can ask a policy
            # about them. Include it after `Azu::Endpoint`:
            #
            #   include Azu::Endpoint(...)
            #   include SessionPrincipal
            #
            # The principal's id is the user's id as text. Roles go here when users have some:
            # `Azu::Auth::Identity.new(user.id.to_s, user.email, [user.role])`.
            module SessionPrincipal
              include Authentication

              private def principal? : Azu::Auth::Principal?
                current_user.try { |user| Azu::Auth::Identity.new(user.id.to_s, user.email) }
              end

              private def principal! : Azu::Auth::Principal
                principal? || raise Azu::Response::AuthenticationError.new
              end
            end
          end

          CRYSTAL
      end

      private def variable : String
        Field::RESERVED.includes?(snake_case_name) ? "record" : snake_case_name
      end

      private def model_source(root : String) : String?
        Dir.glob(File.join(root, "src", "models", "**", "*.cr")).sort.each do |path|
          source = File.read(path)
          return source if source.matches?(/^\s*(?:class|struct)\s+#{model}\b(?!::)/m)
        end
        nil
      end

      # The `@name : Type` arguments of the model's one constructor.
      private def constructor(source : String) : Hash(String, String)?
        signatures = source.scan(/^\s*def initialize(?:\(([^)]*)\))?\s*$/m)
        return unless signatures.size == 1
        text = signatures.first[1]?.try(&.strip) || ""
        arguments = {} of String => String
        text.split(',').map(&.strip).reject(&.empty?).each do |argument|
          match = argument.match(/\A@?([a-z_][a-z0-9_]*) : ([A-Z]\w*\??)(\s*=.*)?\z/) || return
          arguments[match[1]] = match[2] unless match[3]?
        end
        arguments
      end

      # `Post.new(title: "title", user_id: 1_i64)`, or nil when a value cannot be made up. The owner's id is 1.
      private def record_source : String?
        arguments = self.arguments || return
        # A column that is not among the constructor's arguments would be nil, and nobody's.
        return if owner.try { |column| !arguments.has_key?(column) }
        values = arguments.map do |name, type|
          value = name == owner && type.chomp('?') == "String" ? %("1") : value_of(name, type)
          return if value.nil?
          "#{name}: #{value}"
        end
        values.empty? ? "#{model}.new" : "#{model}.new(#{values.join(", ")})"
      end

      private def value_of(name : String, type : String) : String?
        case type.chomp('?')
        when "String"  then name.inspect
        when "Bool"    then "false"
        when "Int32"   then "1"
        when "Int64"   then "1_i64"
        when "Float32" then "1.0_f32"
        when "Float64" then "1.0"
        when "Time"    then "Time.utc"
        when "UUID"    then "UUID.random"
        end
      end
    end
  end
end
