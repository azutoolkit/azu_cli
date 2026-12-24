require "../process_tree"

module AzuCLI
  module SelfUpdate
    # What a program printed and how it ended.
    record Outcome, code : Int32, output : String, error : String do
      def success? : Bool
        code.zero?
      end

      # The last thing it said, for an error message.
      def reason : String
        (error.presence || output).strip.lines.last?.try(&.strip).presence || "exit code #{code}"
      end
    end

    # The programs an update runs (curl, tar, git, shards, the new azu); replaced in specs.
    abstract class System
      # Runs the program to its end; nil when it cannot be started.
      abstract def run(command : String, args : Array(String), chdir : String? = nil, env : Process::Env = nil) : Outcome?
      abstract def installed?(command : String) : Bool

      # Stops the program that is running, when the update is interrupted.
      def stop : Nil
      end
    end

    class LocalSystem < System
      @running : Process?

      def run(command : String, args : Array(String), chdir : String? = nil, env : Process::Env = nil) : Outcome?
        output, error = IO::Memory.new, IO::Memory.new
        process = Process.new(command, args, env: env, chdir: chdir, output: output, error: error)
        @running = process
        status = process.wait
        Outcome.new(status.normal_exit? ? status.exit_code : 128, output.to_s.scrub, error.to_s.scrub)
      rescue IO::Error
        nil
      ensure
        @running = nil
      end

      def installed?(command : String) : Bool
        !Process.find_executable(command).nil?
      end

      def stop : Nil
        @running.try { |process| ProcessTree.terminate(process) }
      end
    end
  end
end
