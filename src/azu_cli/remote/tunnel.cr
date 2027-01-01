require "../process_tree"
require "./monitor"

module AzuCLI::Remote
  # An SSH connection that does nothing but carry one private port of the host to a socket in a directory of ours. A socket and
  # not a port: other users of this machine could reach a port.
  class Tunnel
    WAIT = 5.minutes # somebody may have to compare the fingerprint of a new host, type a passphrase or touch a key

    # ssh gets no Ctrl-C of ours, so that the session can be ended through it first.
    SHELL = %(trap "" INT; exec "$0" "$@")

    getter socket : String
    @process : Process?

    def initialize(@host : String, @port : Int32, @executable : String = "ssh")
      raise ArgumentError.new("--ssh must be a host alias or user@hostname; configure ports/jump hosts in ~/.ssh/config") unless @host.size <= 255 && @host.matches?(Target::HOST)
      @directory = File.join(Dir.tempdir, "azu-#{Random::Secure.hex(6)}")
      @socket = File.join(@directory, "s")
    end

    # Forwarding is all it may do: no command, terminal, agent or shared connection. About a host nobody went to before ssh asks the
    # person, on the terminal and with the fingerprint; one whose key has changed it refuses, whatever `~/.ssh/config` says.
    def arguments : Array(String)
      ["-N", "-T", "-L", "#{@socket}:127.0.0.1:#{@port}",
       "-o", "StrictHostKeyChecking=ask", "-o", "ExitOnForwardFailure=yes", "-o", "ForwardAgent=no", "-o", "ForwardX11=no",
       "-o", "PermitLocalCommand=no", "-o", "RemoteCommand=none", "-o", "ControlMaster=no", "-o", "ControlPath=none", "-o", "SendEnv=-*",
       "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=10", "-o", "ServerAliveCountMax=3",
       "-o", "LogLevel=ERROR", "--", @host]
    end

    def start : Nil
      Dir.mkdir(@directory, 0o700)
      process = Process.new("/bin/sh", ["-c", SHELL, @executable] + arguments, input: Process::Redirect::Close, output: Process::Redirect::Close, error: Process::Redirect::Inherit)
      @process = process
      started = Time.instant
      until File.exists?(@socket)
        raise IO::Error.new("ssh did not connect to #{@host}") if process.terminated? || Time.instant - started > WAIT
        sleep 50.milliseconds
      end
    end

    def alive? : Bool
      @process.try { |process| !process.terminated? } || false
    end

    def stop : Nil
      @process.try { |process| ProcessTree.terminate(process) unless process.terminated? }
      @process = nil
      File.delete?(@socket)
      Dir.delete(@directory) if Dir.exists?(@directory)
    rescue File::Error
      # an empty directory of ours stays in the system's temporary one
    end
  end
end
