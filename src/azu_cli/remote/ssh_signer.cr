require "digest/sha256"
require "./documents"

module AzuCLI::Remote
  # Signs with a person's own SSH key, through their `ssh-keygen`: it asks for the passphrase, uses the ssh-agent, or waits
  # for the touch of a hardware key. This program never reads a private key.
  class SSHSigner
    # In the order OpenSSH tries them.
    DEFAULTS = %w[id_ed25519_sk id_ed25519]
    KINDS    = {"ssh-ed25519", "sk-ssh-ed25519@openssh.com"}

    class Failed < Exception
    end

    class Missing < Failed
    end

    getter path : String
    # `SHA256:...`, as `ssh-keygen -l` prints it.
    getter fingerprint : String
    # The key as an app lists it, without the comment.
    getter public_line : String

    # *path* is the `.pub` file or the private one beside it; without it the first Ed25519 key of `~/.ssh`.
    def self.find(path : String?, home : String = Path.home.to_s, executable : String = "ssh-keygen") : SSHSigner
      candidates = path ? [path] : DEFAULTS.map { |name| File.join(home, ".ssh", name) }
      found = candidates.find { |candidate| File.file?(public_file(candidate)) }
      raise Missing.new(path ? "There is no #{public_file(path)}" : "There is no Ed25519 key in #{home}/.ssh. Give one with --key, or make one: ssh-keygen -t ed25519") unless found
      new(found, executable)
    rescue ex : File::Error | Documents::Malformed
      raise Failed.new("The key cannot be read: #{ex.message}")
    end

    def self.default_path(home : String = Path.home.to_s) : String
      File.join(home, ".ssh", DEFAULTS.last)
    end

    # Makes the default key. `ssh-keygen` asks for the passphrase, and overwrites nothing without asking.
    def self.make(home : String = Path.home.to_s, executable : String = "ssh-keygen") : Nil
      Dir.mkdir_p(File.join(home, ".ssh"), 0o700)
      status = Process.run(executable, ["-t", "ed25519", "-f", default_path(home)], input: Process::Redirect::Inherit, output: Process::Redirect::Inherit, error: Process::Redirect::Inherit)
      raise Failed.new("ssh-keygen made no key") unless status.success?
    rescue File::NotFoundError
      raise Failed.new("#{executable} is not installed: it is part of OpenSSH, 8.1 or newer")
    end

    def self.public_file(path : String) : String
      path.ends_with?(".pub") ? path : "#{path}.pub"
    end

    def initialize(path : String, @executable : String = "ssh-keygen")
      file = SSHSigner.public_file(path)
      kind, _, rest = File.read(file).strip.partition(' ')
      raise Failed.new("#{file} is #{kind.inspect}. Use an Ed25519 key: ssh-keygen -t ed25519") unless kind.in?(KINDS)
      blob = rest.lstrip.partition(' ')[0]
      @fingerprint = "SHA256:#{Base64.strict_encode(Digest::SHA256.digest(Documents.bytes(blob))).rstrip('=')}"
      @public_line = "#{kind} #{blob}"
      private_file = file.rchop(".pub")
      # without the private file the key is in the agent, which finds it by the public one
      @path = File.file?(private_file) ? private_file : file
    end

    # The signature of *document* for *namespace*, without its armor.
    def sign(document : String, namespace : String) : Bytes
      output = IO::Memory.new
      status = Process.run(@executable, ["-Y", "sign", "-f", @path, "-n", namespace], input: IO::Memory.new(document), output: output, error: Process::Redirect::Inherit)
      lines = output.to_s.lines
      raise Failed.new("ssh-keygen did not sign with #{@path}") unless status.success? && lines.first? == "-----BEGIN SSH SIGNATURE-----"
      Documents.bytes(lines.reject(&.starts_with?("-----")).join)
    rescue File::NotFoundError
      raise Failed.new("#{@executable} is not installed: it is part of OpenSSH, 8.1 or newer")
    end
  end
end
