require "./app_wiring"
require "./resource"

module AzuCLI
  module Generate
    # `azu generate run Refund prepare confirm:approval issue`: durable work in several steps (azu's
    # `require "azu/runs"`), in the order given. An `approval` step waits for a person.
    #
    #   src/runs/refund_run.cr
    #   spec/runs/refund_run_spec.cr
    #   src/initializers/runs.cr, and the runs worker in src/worker.cr (once)
    class Run < AppFiles
      INITIALIZER = "src/initializers/runs.cr"
      STEP        = /\A[a-z][a-z0-9_]*\z/
      WORKER      = <<-CRYSTAL
        # Runs the steps of the durable runs in src/runs, beside the queues.
        runs_worker = Azu::Runs.worker
        runs_worker.start
        at_exit { runs_worker.stop }


        CRYSTAL

      record Step, id : String, approval : Bool do
        def class_name : String
          "#{id.camelcase}Step"
        end
      end

      getter snake_case_name : String
      getter class_name : String
      getter steps : Array(Step)

      # *steps* are `name` or `name:approval`, in order.
      def initialize(name : String, steps : Array(String), app_module : String)
        super(app_module)
        @snake_case_name = name.underscore.chomp("_run").presence || raise ArgumentError.new("Name the run after its work, for example `Refund`")
        @class_name = "#{@snake_case_name}_run".camelcase
        @steps = (steps.empty? ? ["work"] : steps).map { |text| parse(text) }
        if twice = @steps.map(&.class_name).tally.find { |_, count| count > 1 }
          raise ArgumentError.new("Two steps would be named #{twice[0]}: give each a name of its own")
        end
        raise ArgumentError.new("A run needs a step that does something, not only approvals") if @steps.all?(&.approval)
      end

      private def parse(text : String) : Step
        id, _, kind = text.partition(':')
        raise ArgumentError.new("#{id.inspect} is not a step name: lower case letters, digits and underscores, starting with a letter") unless id.matches?(STEP)
        raise ArgumentError.new("A step is `#{id}` or `#{id}:approval`, not #{text.inspect}") unless kind.empty? ? !text.includes?(':') : kind == "approval"
        Step.new(id, kind == "approval")
      end

      def approvals : Array(Step)
        steps.select(&.approval)
      end

      def files : Hash(String, String)
        {
          "src/runs/#{snake_case_name}_run.cr"       => source,
          "spec/runs/#{snake_case_name}_run_spec.cr" => spec_source,
        }
      end

      protected def wire(wiring : AppWiring) : Nil
        Run.install(wiring)
      end

      # Durable runs in the app: the initializer, `src/runs` and the worker that runs their steps.
      def self.install(wiring : AppWiring) : Nil
        wiring.file(INITIALIZER, initializer_source)
        wiring.require_directory("runs", before: %w[components middleware channels responses pages endpoints])
        wiring.worker(WORKER, marker: "Azu::Runs.worker")
      end

      def source : String
        String.build do |io|
          io << "module " << app_module << '\n'
          io << "  # The durable run `" << snake_case_name << "`. Each finished step is kept in Redis, so a worker that restarts goes on\n"
          io << "  # where the last one stopped.\n  #\n"
          io << "  #   " << class_name << ".start(id, principal: principal!)\n"
          if gate = approvals.first?
            io << "  #   Azu::Runs.approve(" << class_name << ".run_id(id), \"" << gate.id << "\", principal: principal!)\n"
          end
          io << "  #\n  # A step can run twice (delivery is at least once): give an outside effect `Azu::Runs.current.dedupe_key`.\n"
          io << "  module " << class_name << "\n    NAME = \"" << snake_case_name << "\"\n\n"
          io << "    # What the run is started with. Keep ids here and load the record in the step: this is stored in Redis.\n"
          io << "    struct Input\n      include JSON::Serializable\n\n      getter id : Int64\n    end\n"
          steps.reject(&.approval).each { |step| activity(io, step) }
          definition(io)
          io << "\n    # The run's id comes from the record's, so starting it again for the same record does nothing.\n"
          io << "    def self.run_id(id : Int64) : String\n      \"\#{NAME}-\#{id}\"\n    end\n"
          io << "\n    def self.start(id : Int64, principal : Azu::Auth::Principal) : String\n"
          io << "      Azu::Runs.start(NAME, {id: id}, principal: principal, id: run_id(id))\n    end\n"
          io << "  end\nend\n"
        end
      end

      private def activity(io : IO, step : Step) : Nil
        io << "\n    class " << step.class_name << '\n'
        io << "      def perform(input : Input, context : JoobQPro::Workflows::ActivityContext) : String\n"
        io << "        # Write the step here and give what later steps need. Until then the run fails, without a retry.\n"
        io << "        raise JoobQPro::Workflows::NonRetryableError.new(\"" << snake_case_name << ": " << step.id << " is not written yet\")\n"
        io << "      end\n    end\n"
      end

      private def definition(io : IO) : Nil
        io << "\n    Azu::Runs.define NAME, timeout: 7.days do\n"
        steps.each do |step|
          if step.approval
            io << "      # Any person may decide, an agent never. Name who: by: Azu::Access.role(\"approver\")\n"
            io << "      approval :" << step.id << ", timeout: 2.days\n"
          else
            io << "      step :" << step.id << ", " << step.class_name << ", input: input, retry: retry_policy(attempts: 3)\n"
          end
        end
        io << "    end\n"
      end

      def spec_source : String
        String.build do |io|
          constant = "#{app_module}::#{class_name}"
          io << "require \"../spec_helper\"\n\ndescribe " << constant << " do\n"
          io << "  it \"has its steps in order\" do\n"
          io << "    run = Azu::Runs.blueprints.map(&.definition).find! { |definition| definition.name == " << constant << "::NAME }\n"
          io << "    run.steps.map(&.id).should eq " << step_ids.inspect << "\n  end\n"
          approvals.each do |step|
            io << "\n  it \"waits for a person at " << words(step.id) << "\" do\n"
            io << "    Azu::Runs.gate?(" << constant << "::NAME, \"" << step.id << "\").should_not be_nil\n  end\n"
          end
          io << "\n  it \"has one run for one record\" do\n"
          io << "    " << constant << ".run_id(7_i64).should eq \"" << snake_case_name << "-7\"\n  end\nend\n"
        end
      end

      # azu puts a step after each approval, which ends the run on a no.
      private def step_ids : Array(String)
        steps.flat_map { |step| step.approval ? [step.id, "#{step.id}-decision"] : [step.id] }
      end

      def self.initializer_source : String
        <<-CRYSTAL
          # Durable runs (src/runs): work in several steps that survives a restart and can wait for a person's decision. They
          # are kept in JoobQ's Redis and run by the worker process (src/worker.cr). `azu runs:list` shows them. See
          # docs/reference/api/runs.md in azu.
          require "azu/runs"

          # Who may read and cancel a run it did not start, an operator for example:
          # Azu::Runs.configure do |config|
          #   config.visible = ->(principal : Azu::Auth::Principal, actor : Azu::Runs::Actor?) { principal.has_role?("ops") }
          # end

          CRYSTAL
      end
    end
  end
end
