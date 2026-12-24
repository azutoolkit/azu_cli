require "./app_wiring"
require "./resource"

module AzuCLI
  module Generate
    # `azu generate ai TicketTriage severity:int32 summary:string`: one question to a model (azu's `require "azu/ai"`).
    # With fields, the answer is an `Azu::Request` that passed its rules; without, it is text.
    #
    #   src/ai/ticket_triage.cr
    #   spec/ai/ticket_triage_spec.cr
    #   src/initializers/ai.cr
    class AI < AppFiles
      INITIALIZER = "src/initializers/ai.cr"
      SETTINGS    = <<-ENV
        # Model (azu/ai): anthropic, openai, gemini, grok or custom. Production does not boot without a key.
        AI_PROVIDER=anthropic
        AI_API_KEY=
        # Claude has a default model; the other providers must be told.
        # AI_MODEL=

        ENV

      getter snake_case_name : String
      getter class_name : String
      getter fields : Array(Field)

      def initialize(name : String, attributes : Hash(String, String), app_module : String, root : String = ".")
        super(app_module)
        @snake_case_name = name.underscore
        @class_name = @snake_case_name.camelcase
        if message = AppFiles.fields_error(attributes)
          raise ArgumentError.new(message)
        end
        @fields = attributes.map { |field, type| Field.new(field, type) }
        if Resource::RESERVED_NAMES.includes?(@class_name) || taken?(root)
          raise ArgumentError.new("#{@class_name} is already the name of something else in the app: choose another, for example #{@class_name}Question")
        end
      end

      def files : Hash(String, String)
        {
          "src/ai/#{snake_case_name}.cr"       => source,
          "spec/ai/#{snake_case_name}_spec.cr" => spec_source,
        }
      end

      protected def wire(wiring : AppWiring) : Nil
        AI.install(wiring)
      end

      # The model client in the app: its initializer, `src/ai` and the settings it reads.
      def self.install(wiring : AppWiring) : Nil
        wiring.file(INITIALIZER, initializer_source)
        wiring.require_directory("ai", before: %w[services components endpoints])
        wiring.document_setting("AI_API_KEY", SETTINGS)
      end

      def source : String
        String.build do |io|
          io << "module " << app_module << '\n'
          io << "  # Asks a model: `" << class_name << ".new.call(text)`. The call can take many seconds and can fail with an\n"
          io << "  # `Azu::AI::Error`, so prefer a job or a run to a request someone waits for.\n  #\n"
          io << "  # The text goes to the provider: leave out what must not leave your systems. What comes back is untrusted\n"
          io << "  # input" << (fields.empty? ? ": escape it, and do not run it.\n" : ": its shape and rules were checked, not whether it is true.\n")
          io << "  struct " << class_name << '\n'
          io << "    # What the model is told to do, apart from the text.\n"
          io << "    SYSTEM = \"You do the " << words(snake_case_name) << ". Use only what the text says.\"\n"
          answer(io) unless fields.empty?
          io << "\n    def call(text : String) : " << (fields.empty? ? "String" : "Answer") << '\n'
          io << (fields.empty? ? "      Azu::AI.ask(text, system: SYSTEM).text\n" : "      Azu::AI.ask(Answer, text, system: SYSTEM)\n")
          io << "    end\n  end\nend\n"
        end
      end

      private def answer(io : IO) : Nil
        io << "\n    # The answer. The model reads each `Azu::Doc`; an answer that breaks a rule is sent back to it once.\n"
        io << "    struct Answer\n      include Azu::Request\n"
        fields.each do |field|
          io << "\n      @[Azu::Doc(" << title(field.name).inspect << ")]\n      getter " << field.name << " : " << field.crystal_type << '\n'
        end
        rules = fields.reject(&.nilable?).compact_map do |field|
          "      validate #{field.name}, presence: true, size: 1..2000\n" if field.string?
        end
        io << '\n' unless rules.empty?
        rules.each { |rule| io << rule }
        if number = fields.find { |field| !field.string? && !field.bool? && !field.nilable? }
          io << '\n' if rules.empty?
          io << "      # A number needs its limits: validate " << number.name << ", gte: 1, lte: 4\n"
        end
        io << "    end\n"
      end

      def spec_source : String
        String.build do |io|
          io << "require \"../spec_helper\"\nrequire \"azu/ai/testing\"\n\n"
          io << "# Nothing is asked here: the fake answers in place of the model, without a key.\n"
          io << "describe " << app_module << "::" << class_name << " do\n  after_each { Azu::AI.unfake }\n\n"
          if fields.empty?
            io << "  it \"gives the model's text\" do\n"
            io << "    model = Azu::AI.fake { |_request| \"An answer\" }\n\n"
            io << "    " << app_module << "::" << class_name << ".new.call(\"Some text\").should eq \"An answer\"\n"
          else
            io << "  it \"reads the model's answer\" do\n"
            io << "    model = Azu::AI.fake { |_request| {" << fields.map { |field| "#{field.name}: #{sample(field)}" }.join(", ") << "}.to_json }\n\n"
            io << "    answer = " << app_module << "::" << class_name << ".new.call(\"Some text\")\n"
            fields.each { |field| io << "    answer." << field.name << ".should eq " << sample(field) << '\n' }
          end
          io << "    model.requests.first.prompt.should contain \"Some text\"\n  end\n"
          if field = fields.find { |one| one.string? && !one.nilable? }
            io << "\n  it \"refuses an answer that breaks a rule\" do\n"
            wrong = fields.map { |one| "#{one.name}: #{one == field ? %("") : sample(one)}" }.join(", ")
            io << "    Azu::AI.fake { |_request| {" << wrong << "}.to_json }\n\n"
            io << "    expect_raises(Azu::Structured::Invalid) { " << app_module << "::" << class_name << ".new.call(\"Some text\") }\n  end\n"
          end
          io << "end\n"
        end
      end

      def self.initializer_source : String
        <<-CRYSTAL
          # The model the app asks: AI_PROVIDER (anthropic by default), AI_API_KEY and AI_MODEL, from the environment or the
          # git-ignored .env. In production the app does not boot without a key. In specs nothing is asked: use
          # `Azu::AI.fake` (azu/ai/testing). See docs/reference/api/ai.md in azu.
          require "azu/ai"

          CRYSTAL
      end

      # Something else in `src/` has this name at the top level or in the app's module.
      private def taken?(root : String) : Bool
        own = File.join(root, "src", "ai", "#{snake_case_name}.cr")
        pattern = /\b(?:class|struct|module|enum|record|alias)\s+(?:#{app_module}::)?#{class_name}\b/
        Dir.glob(File.join(root, "src", "**", "*.cr")).any? { |path| path != own && File.read(path).matches?(pattern) }
      end
    end
  end
end
