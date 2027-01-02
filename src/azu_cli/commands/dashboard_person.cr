require "../remote/desktop"
require "../remote/memory"
require "../remote/paste"
require "../remote/reach"
require "../remote/ssh_signer"

module AzuCLI::Commands
  # What `azu connect` and `azu approve` share: they talk to a person at a terminal, who has a name and a key in the app's list, and
  # ask only for what they were not told and do not remember.
  module DashboardPerson
    PORT = 7070

    @person : String? = nil
    @key : String? = nil
    @ssh = ""
    @url : String? = nil
    @port : Int32? = nil
    @setup = false

    # The columns of the terminal; replaced in specs.
    property columns : Int32 { UI::Terminal.detect.columns }

    # Whether a person is at the keyboard and sees what is printed, and what they type; replaced in specs, as is what follows.
    property terminal : Proc(Bool) = -> { STDIN.tty? && STDOUT.tty? }
    property input : IO = STDIN
    property memory : Remote::Memory { Remote::Memory.new }
    property desktop : Remote::Desktop { Remote::Desktop.new }

    # `asker` or `approver`, as in the app's configuration.
    abstract def role : String

    private def person_options(parser : OptionParser) : Nil
      parser.on("--setup", "The first time: shows the line with your name and key for the app's configuration") { @setup = true }
      parser.on("--as NAME", "Your name in the app's list (remembered)") { |value| @person = value }
      parser.on("--key PATH", "Your Ed25519 SSH key (remembered; default: ~/.ssh/id_ed25519_sk or id_ed25519)") { |value| @key = value }
    end

    private def signer : Remote::SSHSigner
      found = Remote::SSHSigner.find(@key || memory.key)
      memory.remember(key: @key) if @key
      found
    end

    # Asked for once; then `--as` changes it.
    private def person : String
      known = @person.presence || memory.name
      name = known || ask("Your name in the app's list", ENV["USER"]?.presence || ENV["LOGNAME"]?.presence)
      raise ArgumentError.new("Say who you are with --as") if name.blank?
      raise ArgumentError.new("That name cannot be used") unless usable?(name)
      memory.remember(name: name) unless name == memory.name
      @person = name
    end

    # Where nobody has to approve, the app knows a person by their key: a name they gave before or that of their user does.
    private def likely_name : String
      known = {@person, memory.name, ENV["USER"]?, ENV["LOGNAME"]?}.find { |name| !name.nil? && !name.blank? && usable?(name) }
      name = known || ask("Your name, for the app's list", "me")
      usable?(name) ? name : "me"
    end

    # A list in the environment has `;` between its people.
    private def usable?(name : String) : Bool
      Remote::Documents.shown?(name, Remote::Documents::MAX_NAME) && !name.includes?(';') && !name.includes?('"')
    end

    private def ask(question : String, default : String? = nil) : String
      STDERR.print "#{question}#{" [#{default}]" if default}: "
      input.gets.try(&.strip).presence || default || ""
    end

    private def yes?(question : String) : Bool
      Remote::Paste.answer(input, "#{question} [y/N]: ").try(&.strip.downcase).in?("y", "yes")
    end

    # Prints *message* to send on, and puts it on the clipboard where there is one.
    private def hand_over(message : String, before : String) : Nil
      copied = desktop.copy(message)
      stdout.puts "\n#{before}#{" It is on your clipboard." if copied}\n\n#{message}\n\n"
    end

    private def take(kind : String, lines : -> String? = -> { input.gets }, & : String -> T) : T forall T
      STDERR.puts desktop.clipboard? ? "Copy #{kind} and press Enter, or paste it here:" : "Paste #{kind}:"
      Remote::Paste.read(input, -> { desktop.paste }, ->(problem : String) { STDERR.puts problem }, lines) { |text| yield text }
    end

    # The app somebody named, one they went to before, or the one they say now.
    private def choose_app(named : String?) : Nil
      return unless @ssh.empty? && @url.presence.nil?
      known = memory.apps
      text = named || ask_app(known)
      raise ArgumentError.new("Say which app: its SSH host, or the https address of its listener") if text.blank?
      app = named ? nil : text.to_i?.try { |number| known[number - 1]? if number > 0 }
      app ||= only(known.select(&.called?(text)), text)
      return go_to(text) unless app
      @ssh, @url = app.ssh || "", app.address
      @port ||= app.port
    end

    # Staging and production may have one name.
    private def only(found : Array(Remote::Memory::App), text : String) : Remote::Memory::App?
      addresses = found.map(&.url).uniq!
      raise ArgumentError.new("#{text} is the name of several apps. Say which: #{addresses.join(", ")}") if addresses.size > 1
      found.first?
    end

    private def go_to(text : String) : Nil
      text.matches?(/\Ahttps?:\/\//) ? (@url = text) : (@ssh = text)
    end

    private def ask_app(known : Array(Remote::Memory::App)) : String
      known.each_with_index(1) { |app, number| STDERR.puts "  #{number}  #{app.name}, #{app.url} (#{app.way})" }
      ask(known.empty? ? "Which app? Its SSH host, or the https address of its listener" : "Which app? A number, or another SSH host or address", known.empty? ? nil : "1")
    end

    private def port : Int32
      @port || PORT
    end

    private def reach(cleanup : -> = -> { }, & : Remote::Deployment -> T) : T forall T
      Remote.reach(@ssh, @url, port, cleanup) do |deployment|
        found = deployment.introduction
        memory.remember(Remote::Memory::App.new(found.url, found.app, @ssh.presence, @url.presence, port))
        yield deployment
      end
    end

    # The line of the app's configuration that lets this person in, after which nothing else has to be set up here.
    private def set_up : Result
      own = own_key || return error("Without a key there is nothing to list")
      line = %(people.#{role} #{person.inspect}, "#{own.public_line}")
      hand_over(line, "Send this to whoever maintains the app. It goes into config.remote_dashboard.signed, and is no secret.")
      stdout.puts %(An app that has its people in the environment takes it as\n\nREMOTE_DASHBOARD_#{role == "approver" ? "APPROVERS" : "PEOPLE"}="#{person} #{own.public_line}"\n\n)
      success
    end

    private def own_key : Remote::SSHSigner?
      signer
    rescue ex : Remote::SSHSigner::Missing
      raise ex if @key
      STDERR.puts ex.message
      return unless yes?("Make a key now, #{Remote::SSHSigner.default_path}? ssh-keygen will ask for a passphrase")
      Remote::SSHSigner.make
      signer
    end

    private def whole(value : String, name : String) : Int32
      number = value.to_i?
      raise ArgumentError.new("#{name} must be a whole number above 0") unless number && number > 0
      number
    end
  end
end
