module AzuCLI
  # What the CLI does on SIGINT, SIGTERM and SIGHUP. The system has one handler per process, and several parts of a
  # command can need it at once (the dashboard's terminal, the app it started, a scratch file with its compiler), so
  # each one registers its own cleanup here. A signal runs all of them, the newest first, and then ends the CLI.
  module Termination
    class Scope
      getter? ignore_interrupt : Bool
      getter exit_code : Int32?

      def initialize(@ignore_interrupt : Bool, @exit_code : Int32?, &@cleanup : ->)
      end

      def clean : Nil
        @cleanup.call
      rescue
        # the other scopes still have to run
      end
    end

    @@scopes = [] of Scope
    @@ending = false

    # Registers a cleanup until `leave`. `ignore_interrupt` keeps Ctrl-C for a child that owns the terminal, while the
    # scope is the newest one. `exit_code` replaces the usual 128 + signal.
    def self.enter(ignore_interrupt : Bool = false, exit_code : Int32? = nil, &cleanup : ->) : Scope
      scope = Scope.new(ignore_interrupt, exit_code, &cleanup)
      @@scopes << scope
      Process.on_terminate { |reason| handle(reason) }
      scope
    end

    # Back to the scopes that are left, or to the default signals after the last one.
    def self.leave(scope : Scope) : Nil
      @@scopes.reject!(&.same?(scope))
      {Signal::INT, Signal::TERM, Signal::HUP}.each(&.reset) if @@scopes.empty? && !@@ending
    end

    # Runs the cleanups registered after *scope*: those of fibers the end of the command would leave unfinished.
    def self.clean_above(scope : Scope) : Nil
      position = @@scopes.index(&.same?(scope)) || return
      @@scopes[position + 1..].reverse_each(&.clean)
    end

    # Runs the block with *cleanup* registered.
    def self.with(cleanup : ->, ignore_interrupt : Bool = false, exit_code : Int32? = nil, & : -> T) : T forall T
      scope = enter(ignore_interrupt, exit_code, &cleanup)
      begin
        yield
      ensure
        leave(scope)
      end
    end

    private def self.handle(reason : Process::ExitReason) : Nil
      return if @@ending # a second signal while the first one is still cleaning up
      return if reason.interrupted? && @@scopes.last?.try(&.ignore_interrupt?)

      @@ending = true
      scopes = @@scopes.reverse
      scopes.each(&.clean)
      exit(scopes.compact_map(&.exit_code).last? || code(reason))
    end

    private def self.code(reason : Process::ExitReason) : Int32
      return 130 if reason.interrupted?
      reason.terminal_disconnected? ? 129 : 143
    end
  end
end
