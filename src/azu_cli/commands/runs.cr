require "json"
require "./base"
require "./verify"
require "../runs/runs"
require "../utils"

module AzuCLI
  module Commands
    # What the four `runs:*` commands share: the runner that compiles the script, the project's app file and
    # how azu/runs' answers and refusals become results.
    abstract class RunsCommand < Base
      property runner : Runs::Runner = Verify::DEFAULT_RUNNER

      def native_json? : Bool
        true
      end

      # Asks azu/runs in the project: its answer, or the error result for a refusal or an app that did not load.
      protected def ask(request : Hash(String, JSON::Any)) : JSON::Any | Result
        unless Runs.available?
          return Result.error("The installed azu has no durable runs: azu/runs needs azu 1.12.0 or later (#{Runs::MODULE} is missing)")
        end
        Runs.call("./src/#{Utils.project_name}.cr", request, runner)
      rescue ex : Runs::Refused
        Result.error(ex.message || "azu/runs refused")
      rescue ex : Runs::Error
        Result.error(ex.message || "the runs could not be read")
      end

      protected def request(action : String, **fields) : Hash(String, JSON::Any)
        hash = {"action" => JSON::Any.new(action)}
        fields.each { |key, value| hash[key.to_s] = JSON.parse(value.to_json) unless value.nil? }
        hash
      end

      protected def document(answer : JSON::Any) : String
        hash = answer.as_h.dup
        hash.delete("ok")
        {"v" => JSON::Any.new(1_i64)}.merge(hash).to_json
      end

      protected def one_id(usage : String) : String | Result
        return usage_error("#{name} takes #{usage} (got #{positional.size} argument(s))") unless positional.size == 1
        id = positional.first
        return usage_error("#{id.inspect} is not a run id") unless id.matches?(/\A[A-Za-z0-9_.:-]{1,128}\z/)
        id
      end

      protected def help_notes_common : String
        "Compiles and loads src/<project>.cr (the server is not started) and asks azu/runs, as the operator " \
        "cli:<user>; needs azu 1.12.0 or later in lib/azu and the app's Redis (REDIS_URL from .env)."
      end
    end

    # The newest runs, whoever started them.
    class RunsList < RunsCommand
      @status : String? = nil
      @limit = 20

      def initialize
        super("runs:list", "List the app's durable runs (azu/runs), newest first")
      end

      protected def options(parser : OptionParser) : Nil
        parser.on("--status STATE", "Only runs in this state: #{Runs::STATUSES.join(", ")}") do |value|
          raise ArgumentError.new("--status must be one of #{Runs::STATUSES.join(", ")} (got #{value})") unless Runs::STATUSES.includes?(value)
          @status = value
        end
        parser.on("--limit N", "How many runs (1-500, default 20)") do |value|
          limit = value.to_i?
          raise ArgumentError.new("--limit must be a number from 1 to 500 (got #{value})") unless limit && 1 <= limit <= 500
          @limit = limit
        end
      end

      def execute : Result
        return usage_error("runs:list takes no arguments (got #{positional.join(" ")})") unless positional.empty?
        answer = ask(request("list", status: @status, limit: @limit))
        return answer if answer.is_a?(Result)

        if json?
          stdout.puts document(answer)
        else
          runs = answer["runs"].as_a
          stdout.puts "No runs" if runs.empty?
          runs.each { |run| stdout.puts Runs.line(run) }
        end
        success
      end

      protected def help_notes : String
        <<-HELP
          #{help_notes_common}
          Each line: id, definition, state, who started it ("(agent)" for an agent), the approval step it waits
          on, its age. Reading runs is safe for an agent; deciding them is not (see runs:approve).

          With --json stdout is one document: {v, runs: [{id, name, status, actor, steps, waiting, error,
          started_at, closed_at}]}. Exit codes: 0 done, 1 the app could not be loaded, 2 invalid usage.
          HELP
      end

      def examples : Array(String)
        ["azu runs:list", "azu runs:list --status running --json"]
      end
    end

    # One run, step by step.
    class RunsShow < RunsCommand
      def initialize
        super("runs:show", "Show one durable run: its steps, attempts, errors and the approval it waits on")
      end

      protected def usage_arguments : String
        "<run-id> [options]"
      end

      def execute : Result
        id = one_id("one run id")
        return id if id.is_a?(Result)
        answer = ask(request("show", id: id))
        return answer if answer.is_a?(Result)

        if json?
          stdout.puts document(answer)
        else
          Runs.details(answer["run"]).each { |line| stdout.puts line }
        end
        success
      end

      protected def help_notes : String
        <<-HELP
          #{help_notes_common}
          With --json stdout is one document: {v, run: {id, name, status, actor, steps: [{id, state, attempts,
          error}], waiting: {step, since}, error, started_at, closed_at}}. No input or output values are shown.

          Exit codes: 0 done, 1 no such run or the app could not be loaded, 2 invalid usage.
          HELP
      end

      def examples : Array(String)
        ["azu runs:show 3f2c...", "azu runs:show 3f2c... --json"]
      end
    end

    # Cancels a run: its steps not started never run.
    class RunsCancel < RunsCommand
      @reason : String? = nil
      @yes = false
      @dry_run = false

      def initialize
        super("runs:cancel", "Cancel a durable run (steps not started never run)")
      end

      protected def usage_arguments : String
        "<run-id> [options]"
      end

      protected def options(parser : OptionParser) : Nil
        parser.on("--reason TEXT", "Why, recorded on the run") { |value| @reason = value }
        parser.on("--yes", "Cancel without asking") { @yes = true }
        parser.on("--dry-run", "Show the run, cancel nothing") { @dry_run = true }
      end

      def execute : Result
        id = one_id("one run id")
        return id if id.is_a?(Result)
        if refusal = confirmation("Cancel run #{id}?", @yes || @dry_run)
          return refusal
        end
        answer = ask(request("cancel", id: id, reason: @reason, dry_run: @dry_run))
        return answer if answer.is_a?(Result)

        if json?
          stdout.puts document(answer)
        else
          stdout.puts Runs.line(answer["run"])
          stdout.puts(@dry_run ? "Nothing cancelled (--dry-run)" : (answer["cancelled"].as_bool ? "Cancelled" : "The run had already finished"))
        end
        success
      end

      protected def help_notes : String
        <<-HELP
          #{help_notes_common}
          Without a terminal it needs --yes. With --json stdout is one document: {v, cancelled, run}; cancelled
          is false when the run had already finished or with --dry-run.

          Exit codes: 0 done, 1 no such run or the app could not be loaded, 2 invalid usage or no --yes without
          a terminal.
          HELP
      end

      def examples : Array(String)
        ["azu runs:cancel 3f2c... --dry-run", "azu runs:cancel 3f2c... --reason \"wrong branch\""]
      end
    end

    # A person's decision on an approval step. Only at a terminal: there is no option that answers for them.
    class RunsApprove < RunsCommand
      REFUSAL = "approving is a person's decision: run it in a terminal"

      @decline = false
      @note : String? = nil

      # Whether a person is at the keyboard, and their answer; replaced in specs.
      property terminal : Proc(Bool) = -> { STDIN.tty? }
      property answer : Proc(String?) = -> { STDIN.gets }

      def initialize
        super("runs:approve", "Approve (or decline) the approval step a durable run waits on, at a terminal")
      end

      def native_json? : Bool
        false
      end

      def supports_json? : Bool
        false
      end

      protected def usage_arguments : String
        "<run-id> <step> [options]"
      end

      protected def options(parser : OptionParser) : Nil
        parser.on("--decline", "Decline: the run fails") { @decline = true }
        parser.on("--note TEXT", "A note recorded with the decision") { |value| @note = value }
      end

      def execute : Result
        return usage_error(REFUSAL) unless terminal.call
        return usage_error("runs:approve takes a run id and a step (got #{positional.size} argument(s))") unless positional.size == 2
        id, step = positional
        return usage_error("#{id.inspect} is not a run id") unless id.matches?(/\A[A-Za-z0-9_.:-]{1,128}\z/)
        return usage_error("#{step.inspect} is not a step name") unless step.matches?(/\A[A-Za-z0-9_-]{1,64}\z/)

        shown = ask(request("show", id: id))
        return shown if shown.is_a?(Result)
        Runs.details(shown["run"]).each { |line| stdout.puts line }
        verb = @decline ? "Decline" : "Approve"
        STDERR.print "#{verb} #{step} of run #{id} as #{Runs.operator}? [y/N]: "
        return Result.error("Cancelled") unless answer.call.try(&.strip.downcase.starts_with?("y"))

        decided = ask(request("approve", id: id, step: step, approve: !@decline, note: @note))
        return decided if decided.is_a?(Result)
        # The run's state right after the signal is the one before the worker acts on it: azu runs:show tells what
        # happened next.
        stdout.puts "#{@decline ? "Declined" : "Approved"} #{step} of run #{id}"
        success
      end

      protected def help_notes : String
        <<-HELP
          #{help_notes_common}
          Shows the run, asks [y/N] and sends the decision with Azu::Runs.approve. It needs a terminal and has
          no --yes: an agent or a script cannot answer for a person (exit code 2). The approval step's by: rule
          is asked of the operator cli:<user> (role "operator"); azu refuses a step that is not waiting.

          Exit codes: 0 decided, 1 refused by azu/runs (the message says why), no such run, or the answer was
          no; 2 invalid usage or no terminal.
          HELP
      end

      def examples : Array(String)
        ["azu runs:approve 3f2c... ship", "azu runs:approve 3f2c... ship --decline --note \"not today\""]
      end
    end
  end
end
