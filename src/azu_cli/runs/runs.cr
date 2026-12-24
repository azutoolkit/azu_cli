require "json"
require "../scratch_file"

module AzuCLI
  # Durable runs (azu/runs, azu 1.12.0 and later): `azu runs:list`, `runs:show`, `runs:cancel` and `runs:approve`.
  # Each one compiles and loads the application (its server is not started) with a small script that asks azu/runs
  # and writes one JSON document. The script acts as an operator, `cli:<user>`: it reads every run (it holds the
  # application's Redis anyway), and `Runs.approve` still asks that operator what the approval step's `by:` requires.
  module Runs
    # The file an azu with durable runs installs; without it the project's azu has no runs.
    MODULE = "lib/azu/src/azu/runs/runs.cr"
    # The variable that carries the request to the script, and the one naming the file it writes its answer to.
    REQUEST = "AZU_RUNS_REQUEST"
    OUTPUT  = "AZU_RUNS_OUTPUT"
    # A run's states, as `Azu::Runs::Status#status` names them.
    STATUSES = %w[pending running completed failed terminated cancelled timed_out continued_as_new]

    alias Runner = Proc(String, Array(String), Hash(String, String?)?, {String, Int32})

    class Error < Exception
    end

    # azu/runs refused the request (the step's `by:` refused the operator, the step is not waiting, the run
    # finished) or there is no such run: the message is azu's.
    class Refused < Error
      getter kind : String

      def initialize(message : String, @kind : String)
        super(message)
      end
    end

    # Whether the project's installed azu has durable runs.
    def self.available?(dir : String = ".") : Bool
      File.exists?(File.join(dir, MODULE))
    end

    # Who the commands act as: `cli:` and the user's login name.
    def self.operator : String
      "cli:#{ENV["USER"]?.presence || ENV["USERNAME"]?.presence || "operator"}"
    end

    # The script: loads the application, reads the request from `REQUEST` and writes the answer to the file
    # named by `OUTPUT`. It never reads stdin: a decision is asked for by the command, before the script runs.
    def self.script(app_file : String) : String
      <<-CRYSTAL
        require "json"
        require #{app_file.inspect}
        require "azu/runs"

        def __azu_runs_row(state : JoobQPro::Workflows::State) : JSON::Any
          row = JSON.parse(Azu::Runs::Status.of(state).to_json).as_h
          row["started_at"] = JSON::Any.new(state.started_at)
          row["closed_at"] = JSON::Any.new(state.closed_at)
          JSON::Any.new(row)
        end

        def __azu_runs_state(id : String) : JoobQPro::Workflows::State
          Azu::Runs.state(id) || raise Azu::Runs::NotFound.new(id)
        end

        def __azu_runs_answer(request : JSON::Any, operator : Azu::Auth::Principal) : String
          id = request["id"]?.try(&.as_s?) || ""
          case request["action"].as_s
          when "list"
            status = request["status"]?.try(&.as_s?).try { |name| JoobQPro::Workflows::WorkflowStatus.parse(name) }
            limit = request["limit"]?.try(&.as_i?) || 20
            {ok: true, runs: Azu::Runs.client.list(status, 0, limit).map { |state| __azu_runs_row(state) }}.to_json
          when "show"
            {ok: true, run: __azu_runs_row(__azu_runs_state(id))}.to_json
          when "cancel"
            __azu_runs_state(id)
            cancelled = !request["dry_run"]?.try(&.as_bool?) &&
                        Azu::Runs.client.cancel(id, request["reason"]?.try(&.as_s?) || "cancelled by \#{operator.id}")
            {ok: true, cancelled: cancelled, run: __azu_runs_row(__azu_runs_state(id))}.to_json
          when "approve"
            decision = Azu::Runs.approve(id, request["step"].as_s, principal: operator,
              approve: request["approve"].as_bool, note: request["note"]?.try(&.as_s?))
            {ok: true, decision: decision, run: __azu_runs_row(__azu_runs_state(id))}.to_json
          else
            {ok: false, kind: "invalid", error: "unknown action"}.to_json
          end
        rescue ex : Azu::Runs::NotFound
          {ok: false, kind: "not_found", error: ex.message}.to_json
        rescue ex : Azu::Runs::Refused
          {ok: false, kind: "refused", error: ex.message}.to_json
        end

        __azu_runs_request = JSON.parse(ENV["#{REQUEST}"])
        __azu_runs_operator = Azu::Auth::Identity.new(__azu_runs_request["operator"].as_s, roles: ["operator"], auth_scheme: :cli)
        File.write(ENV["#{OUTPUT}"], __azu_runs_answer(__azu_runs_request, __azu_runs_operator))
        CRYSTAL
    end

    # Runs the script from the project directory through `runner` with `request` (the operator is added) and
    # answers the document it wrote. Raises `Refused` when azu/runs refused, `Error` when the app did not load.
    def self.call(app_file : String, request : Hash(String, JSON::Any), runner : Runner, dir : String = Dir.current) : JSON::Any
      raise Error.new("#{app_file} does not exist") unless File.exists?(File.join(dir, app_file))
      request = request.merge({"operator" => JSON::Any.new(operator)})
      ScratchFile.with("tmp_runs_", script(app_file), dir) do |path|
        report = "#{path}.json"
        begin
          output, code = runner.call("crystal", ["run", path], {REQUEST => request.to_json, OUTPUT => report} of String => String?)
          unless code.zero? && File.exists?(report)
            raise Error.new("the application could not be loaded to read its runs:\n#{output.lines.last(20).join('\n')}")
          end
          answer(File.read(report))
        ensure
          File.delete?(report)
        end
      end
    end

    # The document the script wrote; a refusal raises `Refused`.
    def self.answer(content : String) : JSON::Any
      document = JSON.parse(content)
      unless document["ok"]?.try(&.as_bool?)
        raise Refused.new(document["error"]?.try(&.as_s?) || "azu/runs refused", document["kind"]?.try(&.as_s?) || "refused")
      end
      document
    rescue ex : JSON::ParseException
      raise Error.new("the application's answer is not valid JSON: #{ex.message}")
    end

    # One run on one line: id, name, state, who started it (an agent marked), the step it waits on, its age.
    def self.line(run : JSON::Any, now : Time = Time.utc) : String
      actor = run["actor"]?.try(&.as_h?)
      who = actor ? "#{actor["id"]}#{actor["agent"]?.try(&.as_bool?) ? " (agent)" : ""}" : "-"
      waiting = run["waiting"]?.try(&.as_h?).try { |found| "waits on #{found["step"]}" }
      age = run["started_at"]?.try(&.as_i64?).try { |millis| age(now - Time.unix_ms(millis)) }
      [run["id"].as_s, run["name"].as_s, run["status"].as_s, who, waiting, age].compact.join("  ")
    end

    def self.age(span : Time::Span) : String
      return "#{span.total_seconds.to_i}s ago" if span < 1.minute
      return "#{span.total_minutes.to_i}m ago" if span < 1.hour
      return "#{span.total_hours.to_i}h ago" if span < 1.day
      "#{span.days}d ago"
    end

    # The run as a person reads it: the line, then its steps and the error.
    def self.details(run : JSON::Any, now : Time = Time.utc) : Array(String)
      lines = [line(run, now)]
      run["steps"]?.try(&.as_a?).try &.each do |step|
        error = step["error"]?.try(&.as_s?).try { |text| "  #{text}" }
        lines << "  #{step["id"]}  #{step["state"]}  attempts #{step["attempts"]}#{error}"
      end
      run["error"]?.try(&.as_s?).try { |error| lines << "error: #{error}" }
      lines
    end
  end
end
