require "json"
require "../scratch_file"

module AzuCLI
  # The `models` step of `azu verify`: what azu's `Azu::Verify` (azu/verify, azu 1.14.0 and later) finds in the
  # application without running it. That covers the durable runs it declares (a run that never ends, a wait with no
  # timeout, a step left undone on failure) and the access rules of its routes (a privileged route without MFA, a write
  # an agent makes for no person, a public write that skips CSRF). An error that nothing exempts fails the step.
  module Models
    MARKER = "AZU_VERIFY_JSON:"
    # The file an azu with the checks installs; without it the project's azu cannot run them.
    MODULE = "lib/azu/src/azu/verify/verify.cr"
    # The variable that names the file the script writes its document to.
    OUTPUT = "AZU_VERIFY_OUTPUT"

    alias Runner = Proc(String, Array(String), Hash(String, String?)?, {String, Int32})

    class Error < Exception
    end

    # One finding, as `Azu::Verify::Finding` writes it.
    record Finding, check : String, subject : String, message : String, severity : String,
      handler : String? = nil, exempt : String? = nil do
      include JSON::Serializable

      # True when this finding fails the step: an error nothing exempted.
      def failing? : Bool
        severity == "error" && exempt.nil?
      end

      # One line for a person.
      def line : String
        mark = exempt ? "exempt " : (severity == "error" ? "error  " : "warning")
        text = "#{mark} #{check} #{subject}: #{message}"
        exempt.try { |reason| text += " (#{reason})" }
        text
      end
    end

    # Whether the project's installed azu has the checks.
    def self.available?(dir : String = ".") : Bool
      File.exists?(File.join(dir, MODULE))
    end

    # The script that loads the application (its server is not started) and writes what the checks found to the file
    # named by `OUTPUT`, or prints it after `MARKER` without it.
    def self.script(app_file : String) : String
      <<-CRYSTAL
        require "json"
        require #{app_file.inspect}
        require "azu/verify"

        if path = ENV["#{OUTPUT}"]?
          File.write(path, Azu::Verify.to_json)
        else
          puts "#{MARKER}\#{Azu::Verify.to_json}"
        end
        CRYSTAL
    end

    # The findings in the output of the script; the application may log around the marker line.
    def self.parse(output : String) : Array(Finding)
      line = output.lines.reverse!.find(&.starts_with?(MARKER)) || raise Error.new("the application did not report what the checks found")
      findings = JSON.parse(line.lchop(MARKER))["findings"]?.try(&.as_a?) || raise Error.new("the checks reported no \"findings\" list")
      findings.map { |finding| Finding.from_json(finding.to_json) }
    rescue ex : JSON::ParseException | JSON::SerializableError | TypeCastError
      raise Error.new("what the checks reported is not valid JSON: #{ex.message}")
    end

    # Compiles and runs the script from the project directory through `runner` and reads its findings.
    def self.current(app_file : String, runner : Runner, dir : String = Dir.current) : Array(Finding)
      raise Error.new("#{app_file} does not exist") unless File.exists?(File.join(dir, app_file))
      ScratchFile.with("tmp_verify_", script(app_file), dir) do |path|
        report = "#{path}.json"
        begin
          output, code = runner.call("crystal", ["run", path], {OUTPUT => report} of String => String?)
          raise Error.new("the application could not be loaded to check it:\n#{output.lines.last(20).join('\n')}") unless code.zero?
          File.exists?(report) ? parse("#{MARKER}#{File.read(report)}") : parse(output)
        ensure
          File.delete?(report)
        end
      end
    end
  end
end
