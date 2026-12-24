require "json"
require "./base"
require "./test"
require "../generate_plan"
require "../contracts/contracts"
require "../verify/models"
require "../verify/verified"
require "../utils"

module AzuCLI
  module Commands
    # `azu verify`: is the change done? Format, compile, contracts, models, verified types, lint and specs, in that
    # order, as one answer. The first step
    # that fails ends the run: what comes after it would only repeat the same problem (specs that cannot compile).
    class Verify < Base
      STEPS = %w[format compile contracts models verified lint specs]

      # Runs a tool and answers what it printed (stdout and stderr together) and its exit code. Specs give a fake.
      alias Runner = Proc(String, Array(String), Hash(String, String?)?, {String, Int32})

      # What a tool prints is passed on to stderr as it comes, and kept to be read.
      DEFAULT_RUNNER = Runner.new do |command, args, env|
        captured = IO::Memory.new
        sink = IO::MultiWriter.new(captured, STDERR)
        status = Process.run(command, args, env: env, output: sink, error: sink)
        {captured.to_s, status.success? ? 0 : (status.exit_code.zero? ? 1 : status.exit_code)}
      end

      # One step's answer. `fields` are what the step adds to its part of the document.
      record Step, name : String, ok : Bool, skipped : String? = nil, duration_seconds : Float64 = 0.0,
        fields : Hash(String, JSON::Any) = {} of String => JSON::Any do
        def to_json(json : JSON::Builder) : Nil
          json.object do
            json.field "name", name
            json.field "ok", ok
            json.field "skipped", skipped if skipped
            json.field "duration_seconds", duration_seconds
            fields.each { |key, value| json.field key, value }
          end
        end

        # One line for a person.
        def line : String
          if reason = skipped
            "skipped #{name}: #{reason}"
          elsif ok
            "ok      #{name} (#{duration_seconds}s)"
          else
            "FAILED  #{name}: #{Report.summary(self)}"
          end
        end
      end

      property runner : Runner = DEFAULT_RUNNER
      getter skip = [] of String

      def initialize
        super("verify", "Check that the project is done: format, compile, contracts, models, verified types, lint and specs, in one run")
      end

      def native_json? : Bool
        true
      end

      protected def options(parser : OptionParser) : Nil
        parser.on("--skip STEP", "Leave out a step: #{STEPS.join(", ")} (repeat it, or separate them with commas)") do |steps|
          @skip.concat(steps.split(',').map(&.strip).reject(&.empty?))
        end
      end

      protected def help_notes : String
        "The steps: `crystal tool format --check src spec`, `crystal build --no-codegen -f json <main>` (the first\n" \
        "target in shard.yml), the contracts (what src/<project>.cr promises, from azu/contract, against\n" \
        "azu.contracts.lock; skipped without the file or with an azu older than 1.11.0), the models (what azu/verify\n" \
        "finds in the runs and route access rules; azu 1.14.0 and later), the types marked @[Azu::Verified] (no\n" \
        "not_nil!, .as(, uninitialized, rescue-all, SQL text, processes or sleep), ameba when lib/ameba is\n" \
        "installed, then the specs as `azu test` runs them. The first\n" \
        "failure ends the run; the steps after it are reported as skipped. With --json stdout is one document:\n" \
        "{v, ok, exit_code, failed_step, duration_seconds, steps: [{name, ok, skipped?, duration_seconds, ...}]}.\n" \
        "A failed step carries what went wrong: format `files`, compile `diagnostics` and `error` (the compiler's\n" \
        "own JSON; `error` is its root cause), contracts `error: \"spec_mutation\"` and `changes` ({symbol, kind,\n" \
        "change, before, after}; a person accepts them with azu contracts:accept), models `findings` ({check, subject,\n" \
        "message, severity, handler?, exempt?}; an error nothing exempts fails it), verified `issues` ({file, line,\n" \
        "rule, message, type}), lint `issues`, specs the fields\n" \
        "of `azu test --json`. What the tools\n" \
        "print goes to stderr."
      end

      def examples : Array(String)
        ["azu verify", "azu verify --json", "azu verify --skip specs"]
      end

      def execute : Result
        if early = preflight
          return early
        end
        unknown = @skip.reject { |step| STEPS.includes?(step) }
        unless unknown.empty?
          return usage_error("Unknown step #{unknown.join(", ")}: the steps are #{STEPS.join(", ")}")
        end

        started = Time.instant
        steps = run_steps
        failed = steps.find { |step| !step.ok && step.skipped.nil? }
        code = failed ? 1 : 0
        if json?
          stdout.puts document(steps, failed, code, (Time.instant - started).total_seconds.round(2))
        else
          steps.each { |step| stdout.puts step.line }
        end
        return success("Verified") unless failed
        Result.error("Verification failed at #{failed.name}", code)
      end

      # Every step, in order; after the first failure the rest are skipped.
      def run_steps : Array(Step)
        failed = false
        STEPS.map do |name|
          if @skip.includes?(name)
            Step.new(name, true, "--skip")
          elsif failed
            Step.new(name, false, "earlier failure")
          else
            step = timed(name) { run_step(name) }
            failed = !step.ok && step.skipped.nil?
            step
          end
        end
      end

      def document(steps : Array(Step), failed : Step?, code : Int32, duration : Float64) : String
        JSON.build do |json|
          json.object do
            json.field "v", 1
            json.field "ok", failed.nil?
            json.field "exit_code", code
            json.field "failed_step", failed.try(&.name)
            json.field "duration_seconds", duration
            json.field "steps", steps
          end
        end
      end

      private def timed(name : String, & : -> Step) : Step
        started = Time.instant
        step = yield
        step.copy_with(duration_seconds: (Time.instant - started).total_seconds.round(2))
      rescue File::NotFoundError | IO::Error
        Step.new(name, false, fields: {"error" => JSON::Any.new("crystal is not on PATH")})
      end

      private def run_step(name : String) : Step
        case name
        when "format"    then format
        when "compile"   then compile
        when "contracts" then contracts
        when "models"    then models
        when "verified"  then verified
        when "lint"      then lint
        else                  specs
        end
      end

      private def format : Step
        directories = %w[src spec].select { |directory| Dir.exists?(directory) }
        return Step.new("format", true, "no src or spec directory") if directories.empty?
        output, code = runner.call("crystal", ["tool", "format", "--check"] + directories, nil)
        files = Report.unformatted(output)
        fields = {} of String => JSON::Any
        fields["files"] = JSON::Any.new(files.map { |file| JSON::Any.new(file) }) unless code.zero?
        fields["error"] = JSON::Any.new(Report.tail(output)) if !code.zero? && files.empty?
        Step.new("format", code.zero?, fields: fields)
      end

      private def compile : Step
        main = GeneratePlan.main_file(".")
        return Step.new("compile", false, fields: {"error" => JSON::Any.new({"message" => JSON::Any.new("#{main} does not exist")})}) unless File.exists?(main)
        output, code = runner.call("crystal", ["build", "--no-codegen", "-f", "json", main], nil)
        return Step.new("compile", true, fields: {"main" => JSON::Any.new(main)}) if code.zero?
        diagnostics = Report.diagnostics(output)
        fields = {"main" => JSON::Any.new(main), "diagnostics" => JSON::Any.new(diagnostics)}
        fields["error"] = diagnostics.last? || JSON::Any.new({"message" => JSON::Any.new(Report.tail(output))})
        Step.new("compile", false, fields: fields)
      end

      # The promises of the app (`Azu::Contract::Lock`) against `azu.contracts.lock`.
      private def contracts : Step
        return Step.new("contracts", true, "the installed azu cannot list contracts (azu/contract, azu 1.11.0 or later)") unless Contracts.available?
        current = Contracts.current("./src/#{Utils.project_name}.cr", runner)
        locked = Contracts.read
        return Step.new("contracts", true, "no #{Contracts::FILE}: review the promises, then run azu contracts:accept") unless locked
        changes = Contracts.changes(locked, current)
        fields = {"entries" => JSON::Any.new(current.size.to_i64)}
        return Step.new("contracts", true, fields: fields) if changes.empty?
        fields["error"] = JSON::Any.new("spec_mutation")
        fields["changes"] = JSON.parse(changes.to_json)
        Step.new("contracts", false, fields: fields)
      rescue ex : Contracts::Error
        Step.new("contracts", false, fields: {"error" => JSON::Any.new(ex.message || "the contracts could not be read")})
      end

      # What azu/verify finds in the app's runs and route access rules (`Azu::Verify`).
      private def models : Step
        return Step.new("models", true, "the installed azu cannot check models (azu/verify, azu 1.14.0 or later)") unless Models.available?
        findings = Models.current("./src/#{Utils.project_name}.cr", runner)
        failing = findings.count(&.failing?)
        fields = {
          "findings" => JSON.parse(findings.to_json),
          "errors"   => JSON::Any.new(failing.to_i64),
          "warnings" => JSON::Any.new(findings.count { |finding| finding.severity == "warning" && finding.exempt.nil? }.to_i64),
        }
        Step.new("models", failing.zero?, fields: fields)
      rescue ex : Models::Error
        Step.new("models", false, fields: {"error" => JSON::Any.new(ex.message || "the app could not be checked")})
      end

      # The rules for the types marked `@[Azu::Verified]`.
      private def verified : Step
        return Step.new("verified", true, "no src directory") unless Dir.exists?("src")
        issues, types = Verified.check(["src"])
        return Step.new("verified", true, "no type is marked @[Azu::Verified]") if types.zero?
        fields = {"types" => JSON::Any.new(types.to_i64), "issues" => JSON.parse(issues.to_json)}
        Step.new("verified", issues.empty?, fields: fields)
      end

      private def lint : Step
        command, args = if File.exists?("bin/ameba")
                          {"bin/ameba", [] of String}
                        elsif File.exists?("lib/ameba/bin/ameba.cr")
                          {"crystal", ["run", "lib/ameba/bin/ameba.cr", "--"]}
                        else
                          return Step.new("lint", true, "ameba is not installed")
                        end
        output, code = runner.call(command, args + ["--format", "json", "--no-color", "src"], nil)
        issues = Report.issues(output)
        fields = {"issues" => JSON::Any.new(issues)}
        fields["error"] = JSON::Any.new(Report.tail(output)) if !code.zero? && issues.empty?
        Step.new("lint", code.zero?, fields: fields)
      end

      private def specs : Step
        return Step.new("specs", true, "no spec directory") unless Dir.exists?("spec")
        started = Time.instant
        # Without the development settings read at the start: the specs would run on the development database.
        output, code = runner.call("crystal", ["spec", "--no-color"], DotEnv.unloaded({"CRYSTAL_ENV" => "test"}))
        run = Test::Run.from(output, code, (Time.instant - started).total_seconds)
        fields = JSON.parse(run.to_json).as_h
        %w[v ok exit_code duration_seconds].each { |key| fields.delete(key) }
        Step.new("specs", code.zero?, fields: fields)
      end

      # Reading what the tools print. Pure functions, so the specs can feed them captured output.
      module Report
        UNFORMATTED = /^formatting '(.+)' produced changes$/

        # The files `crystal tool format --check` would change.
        def self.unformatted(output : String) : Array(String)
          output.lines.compact_map { |line| UNFORMATTED.match(line.strip).try(&.[1].lchop("./")) }
        end

        # The compiler's `-f json` diagnostics: an array of {file, line, column, size, message}, the root cause last.
        # A file under `root` is named relative to it, as the format and lint steps name theirs.
        def self.diagnostics(output : String, root : String = Dir.current) : Array(JSON::Any)
          output.lines.reverse_each do |line|
            text = line.strip
            next unless text.starts_with?("[") && text.ends_with?("]")
            parsed = JSON.parse(text).as_a? rescue nil
            return parsed.map { |entry| relative(entry, root) } if parsed && parsed.all?(&.as_h?)
          end
          [] of JSON::Any
        end

        private def self.relative(entry : JSON::Any, root : String) : JSON::Any
          prefix = root.rstrip('/') + "/"
          file = entry["file"]?.try(&.as_s?)
          return entry unless file && file.starts_with?(prefix)
          hash = entry.as_h.dup
          hash["file"] = JSON::Any.new(file.lchop(prefix))
          JSON::Any.new(hash)
        end

        # Ameba's `--format json` issues as {file, line, column, rule, severity, message}.
        def self.issues(output : String) : Array(JSON::Any)
          start = output.index(/^\{/m) || return [] of JSON::Any
          sources = JSON.parse(output[start..])["sources"]?.try(&.as_a?) || return [] of JSON::Any
          sources.flat_map do |source|
            (source["issues"]?.try(&.as_a?) || [] of JSON::Any).map do |issue|
              location = issue["location"]?
              JSON::Any.new({
                "file"     => source["path"],
                "line"     => location.try(&.["line"]?) || JSON::Any.new(nil),
                "column"   => location.try(&.["column"]?) || JSON::Any.new(nil),
                "rule"     => issue["rule_name"]? || JSON::Any.new(nil),
                "severity" => issue["severity"]? || JSON::Any.new(nil),
                "message"  => issue["message"]? || JSON::Any.new(nil),
              })
            end
          end
        rescue JSON::ParseException
          [] of JSON::Any
        end

        # The last lines of a tool's output, for a failure nothing else explains.
        def self.tail(output : String, lines : Int32 = 20) : String
          output.lines.last(lines).join("\n").strip
        end

        # What a failed step's line says.
        def self.summary(step : Step) : String
          fields = step.fields
          case step.name
          when "format"
            files = fields["files"]?.try(&.as_a?) || [] of JSON::Any
            files.empty? ? fields["error"]?.to_s : "#{files.size} file(s) need formatting: #{files.map(&.as_s).join(", ")}"
          when "compile"
            error = fields["error"]?
            place = error.try { |any| any["file"]? ? "#{any["file"]}:#{any["line"]}:#{any["column"]} " : "" } || ""
            "#{place}#{error.try(&.["message"]?).to_s.lines.first?}"
          when "contracts"
            contracts(fields)
          when "models"
            models(fields)
          when "verified"
            verified(fields)
          when "lint"
            lint(fields)
          else
            if fields["compiled"]? == JSON::Any.new(false)
              "the specs did not compile"
            else
              "#{fields["failures"]?} failure(s), #{fields["errors"]?} error(s)"
            end
          end
        end

        # The verified line, and a line per issue.
        def self.verified(fields : Hash(String, JSON::Any)) : String
          issues = fields["issues"]?.try(&.as_a?) || [] of JSON::Any
          lines = issues.map { |issue| "#{issue["file"]}:#{issue["line"]} #{issue["rule"]} (#{issue["type"]}): #{issue["message"]}" }
          "#{issues.size} issue(s) in types marked @[Azu::Verified]\n" + lines.join("\n")
        end

        # The lint line: how many issues, and the first.
        def self.lint(fields : Hash(String, JSON::Any)) : String
          issues = fields["issues"]?.try(&.as_a?) || [] of JSON::Any
          first = issues.first?
          first ? "#{issues.size} issue(s), first #{first["file"]}:#{first["line"]} #{first["rule"]}: #{first["message"]}" : fields["error"]?.to_s
        end

        # The models line, and a line per finding that is not exempt, errors first.
        def self.models(fields : Hash(String, JSON::Any)) : String
          findings = fields["findings"]?.try(&.as_a?) || return fields["error"]?.to_s
          listed = findings.map { |finding| Models::Finding.from_json(finding.to_json) }.reject(&.exempt)
          listed = listed.sort_by { |finding| finding.severity == "error" ? 0 : 1 }
          "#{fields["errors"]?} error(s), #{fields["warnings"]?} warning(s)\n" + listed.map(&.line).join("\n")
        end

        # The contracts line, and a `-`/`+` line per changed promise.
        def self.contracts(fields : Hash(String, JSON::Any)) : String
          changes = fields["changes"]?.try(&.as_a?) || return fields["error"]?.to_s
          lines = changes.flat_map { |change| Contracts::Change.from_json(change.to_json).lines }
          "#{changes.size} promise(s) changed (spec_mutation); review them, then run azu contracts:accept\n" + lines.join("\n")
        end
      end
    end
  end
end
