require "json"
require "yaml"
require "uri"
require "./check"
require "./system"
require "../native_app"
require "../mail/mail"
require "../declared_infrastructure"
require "../storage/storage"
require "../mailbox/mailbox"

module AzuCLI
  module Diagnostics
    # The diagnostics, run against the project in `root` and the environment `env` reads. None of them
    # changes anything, and none prints the value of a variable or the password of a URL.
    class Checks
      CONNECT_TIMEOUT = 3.seconds
      DEFAULT_PORT    = AzuCLI::Config::Ports::DEV_SERVER
      # Variables the generated app reads that must not keep an example or a short value.
      SECRETS                = {"CSRF_SECRET" => nil, "SESSION_SECRET" => "src/initializers/session.cr"}
      PLACEHOLDER            = /change.?me|secret|password|default|example|xxx|todo|replace/i
      MIN_SECRET_SIZE        = 32
      DEFAULT_DATABASE_PORTS = {"postgres" => 5432, "postgresql" => 5432, "mysql" => 3306}

      getter root : String

      def initialize(@root : String, @env : String -> String?, @system : System = LocalSystem.new)
      end

      def run : Array(Check)
        [crystal, shards, dependencies, database, environment, secrets, port, docker, gitignore, agents] + [infrastructure, mail, public_url, storage, storage_programs, mailbox].compact + native
      end

      def production? : Bool
        environment_name == "production"
      end

      def environment_name : String
        (@env.call("CRYSTAL_ENV").presence || "development").downcase
      end

      # -- crystal and shards -------------------------------------------------------------------

      def crystal : Check
        result = @system.capture("crystal", ["--version"], root)
        return Check.fail("crystal", "crystal was not found", "install Crystal: https://crystal-lang.org/install") unless result && result[0].zero?

        installed = result[1][/Crystal (\d+\.\d+\.\d+)/, 1]?
        return Check.warn("crystal", "could not read the version from '#{result[1].lines.first?.to_s.strip}'", "run 'crystal --version'") unless installed

        floor = crystal_floor
        return Check.ok("crystal", "Crystal #{installed}") unless floor
        return Check.ok("crystal", "Crystal #{installed} (the project needs #{floor} or newer)") if at_least?(installed, floor)

        Check.fail("crystal", "Crystal #{installed} is older than the #{floor} the project needs (shard.yml)", "install Crystal #{floor} or newer")
      end

      # The lower bound in shard.yml's `crystal:` (`1.22.1`, `>= 1.22.1`, `~> 1.22`, `< 2.0, >= 1.22`), or nil when it
      # only has an upper bound.
      def crystal_floor : String?
        requirement = shard_yml.try(&.["crystal"]?).try(&.to_s)
        requirement.try do |text|
          lower_bounds = text.split(',').map(&.strip).reject(&.starts_with?('<'))
          lower_bounds.compact_map(&.[/(\d+\.\d+(?:\.\d+)?)/, 1]?).first?
        end
      end

      private def at_least?(installed : String, floor : String) : Bool
        floor = "#{floor}.0" if floor.count('.') == 1
        SemanticVersion.parse(installed) >= SemanticVersion.parse(floor)
      end

      def shards : Check
        result = @system.capture("shards", ["--version"], root)
        return Check.fail("shards", "shards was not found", "shards ships with Crystal: https://crystal-lang.org/install") unless result && result[0].zero?

        Check.ok("shards", result[1].lines.first?.to_s.strip)
      end

      def dependencies : Check
        return Check.fail("dependencies", "shard.yml was not found in #{root}", "run 'azu doctor' in the root of the project") unless File.exists?(File.join(root, "shard.yml"))

        result = @system.capture("shards", ["check"], root)
        return Check.warn("dependencies", "could not run 'shards check'", "install shards") unless result
        return Check.fail("dependencies", "the installed shards do not match shard.yml / shard.lock", "run 'shards install'") unless result[0].zero?
        return Check.warn("dependencies", "installed, but there is no shard.lock", "run 'shards install' and commit shard.lock") unless File.exists?(File.join(root, "shard.lock"))

        Check.ok("dependencies", "installed and in sync with shard.lock")
      end

      # -- database -----------------------------------------------------------------------------

      def database : Check
        url = @env.call("DATABASE_URL").presence || @env.call("AZU_DATABASE_URL").presence
        return Check.ok("database", "no database configured: the project does not use CQL") if url.nil? && !uses_database?
        return Check.warn("database", "DATABASE_URL is not set", "set DATABASE_URL (see .env.example) or use 'azu db:*' flags") unless url

        url.matches?(/\Asqlite3?:/i) ? sqlite(url) : server_database(url)
      end

      private def uses_database? : Bool
        dependencies = shard_yml.try(&.["dependencies"]?).try(&.as_h?)
        !!dependencies && dependencies.keys.any? { |name| name.as_s == "cql" }
      end

      private def sqlite(url : String) : Check
        file = url.sub(/\Asqlite3?:(\/\/)?/i, "").split('?', 2).first
        return Check.ok("database", "SQLite in memory") if file.empty? || file.lstrip('/').starts_with?(":memory:")

        path = File.expand_path(file, root)
        return Check.ok("database", "SQLite file #{file} is writable") if File.exists?(path) && File::Info.writable?(path)
        return Check.fail("database", "SQLite file #{file} is not writable", "fix its permissions") if File.exists?(path)

        directory = File.dirname(path)
        return Check.fail("database", "the directory of the SQLite file #{file} does not exist", "create #{File.dirname(file)} or fix DATABASE_URL") unless Dir.exists?(directory)
        return Check.fail("database", "the directory of the SQLite file #{file} is not writable", "fix its permissions") unless File::Info.writable?(directory)

        Check.warn("database", "SQLite file #{file} does not exist yet", "run 'azu db:setup'")
      end

      # What is left of a URL once the user and password are cut off at its last "@". A password may hold "@", "/",
      # ":" or "?", so URI.parse would take pieces of it for the host, the port or the path; nothing parsed from the
      # part before the last "@" is ever printed.
      private record ServerUrl, scheme : String, host : String, port : Int32?, path : String, socket : Bool, ambiguous : Bool = false, bad_port : Bool = false

      private def split_server_url(url : String) : ServerUrl?
        scheme, separator, rest = url.partition("://")
        scheme = scheme.downcase
        return if separator.empty? || !DEFAULT_DATABASE_PORTS.has_key?(scheme)

        # An "@" after the first "?" or "#" may be the end of a password that holds a "?" or "#", or part of a query
        # value: either way the host cannot be told from a piece of a secret.
        cut = rest.index(/[?#]/)
        query = cut ? rest[(cut + 1)..] : ""
        return ServerUrl.new(scheme, "", nil, "", false, true) if query.includes?('@')

        location = cut ? rest[0, cut] : rest
        userinfo = location.includes?('@')
        location = location[(location.rindex!('@') + 1)..] if userinfo
        authority, slash, path = location.partition('/')
        socket = authority.empty? || query.split('&').any?(&.starts_with?("host=/"))
        host, port_text = authority_parts(authority)
        port = port_text.try { |text| valid_port(text) }
        # Without "@" the "user:password" of a URL that lost its "@" reads as host:port, and a port that is no port
        # means the text before the ":" may be a user name: say nothing about it.
        return ServerUrl.new(scheme, "", nil, "", false, true) if !userinfo && port_text && port.nil?

        ServerUrl.new(scheme, host, port, "#{slash}#{path}", socket, bad_port: !port_text.nil? && port.nil?)
      end

      private def valid_port(text : String) : Int32?
        number = text.to_i?
        number if number && (1..65535).includes?(number) && text.matches?(/\A\d+\z/)
      end

      private def authority_parts(authority : String) : {String, String?}
        if authority.starts_with?('[') && (close = authority.index(']'))
          rest = authority[(close + 1)..]
          return {authority[1...close], rest.starts_with?(':') ? rest[1..] : nil}
        end

        host, colon, port = authority.partition(':')
        {host, colon.empty? ? nil : port}
      end

      private def server_database(url : String) : Check
        parts = split_server_url(url)
        unless parts
          return Check.fail("database", "DATABASE_URL does not start with postgres:// or mysql://", "use scheme://user:password@host:port/name")
        end
        if parts.ambiguous
          return Check.warn("database", "DATABASE_URL has no '@' before a ':' that is no port, or an '@' after a '?' or '#', so its host cannot be told from the user and password: not checked", "write scheme://user:password@host:port/name and percent-encode '@', '?', '#', '/' and ':' in the user and password (%40, %3F, %23, %2F, %3A)")
        end
        return Check.fail("database", "the port of DATABASE_URL is not a number from 1 to 65535", "use scheme://user:password@host:port/name") if parts.bad_port
        if parts.socket
          return Check.warn("database", "#{parts.scheme} through a unix socket: reachability is not checked", "run 'azu db:status' to test the connection")
        end
        return Check.fail("database", "DATABASE_URL has no usable host", "use scheme://user:password@host:port/name") unless parts.host.matches?(/\A[\w.:-]+\z/)

        port = parts.port || DEFAULT_DATABASE_PORTS[parts.scheme]
        name = parts.path.split('/').last? || ""
        shown = parts.host.includes?(':') ? "[#{parts.host}]" : parts.host
        target = "#{parts.scheme}://#{shown}:#{port}#{name.matches?(/\A[\w.-]+\z/) ? "/#{name}" : ""}"
        if @system.tcp_reachable?(parts.host, port, CONNECT_TIMEOUT)
          Check.ok("database", "#{target} accepts connections (credentials are not tried)")
        else
          Check.fail("database", "cannot connect to #{target} within #{CONNECT_TIMEOUT.total_seconds.to_i}s", "start the database server or fix DATABASE_URL")
        end
      end

      # -- environment --------------------------------------------------------------------------

      # The variables .env.example leaves blank must be set; names only, never values.
      def environment : Check
        example = File.join(root, ".env.example")
        return Check.ok("env", "no .env.example to check against") unless File.exists?(example)

        missing = blank_example_names(File.read(example)).reject { |name| @env.call(name).presence }
        return Check.ok("env", "every variable .env.example leaves blank is set") if missing.empty?

        Check.problem("env", "not set: #{missing.join(", ")}", "set them in .env, .env.local or the process environment (see .env.example)", production?)
      end

      # Names declared `NAME=` without a value, minus those that apply only to a feature the project lacks.
      def blank_example_names(text : String) : Array(String)
        names = text.lines.compact_map { |line| line[/\A([A-Z][A-Z0-9_]*)=\s*\z/, 1]? }
        names.select { |name| (feature = SECRETS[name]?).nil? || File.exists?(File.join(root, feature)) }
      end

      def secrets : Check
        weak = SECRETS.keys.select { |name| (value = @env.call(name).presence) && weak_secret?(value) }
        hardcoded = hardcoded_secret_files
        return Check.ok("secrets", "no weak or hard-coded secrets found") if weak.empty? && hardcoded.empty?

        message = [] of String
        message << "#{weak.join(", ")} look like a placeholder or are shorter than #{MIN_SECRET_SIZE} characters" unless weak.empty?
        message << "a secret is written into #{hardcoded.join(", ")}" unless hardcoded.empty?
        Check.problem("secrets", message.join("; "), "generate one with 'openssl rand -hex 32' and read it from the environment", production?)
      end

      private def weak_secret?(value : String) : Bool
        value.size < MIN_SECRET_SIZE || value.matches?(PLACEHOLDER)
      end

      private def hardcoded_secret_files : Array(String)
        Dir.glob(File.join(root, "src", "**", "*.cr")).select { |file| File.read(file).matches?(/\bsecret(_key)?\s*=\s*"[^"#]{8,}"/) }
          .map(&.sub("#{root}/", ""))
      end

      # -- machine ------------------------------------------------------------------------------

      def port : Check
        raw = @env.call("PORT").presence
        number = raw ? raw.to_i? : DEFAULT_PORT
        return Check.fail("port", "PORT is not a port number", "set PORT to a number between 1 and 65535") unless number && (1..65535).includes?(number)
        case @system.port_state(number)
        in .free? then Check.ok("port", "port #{number} is free")
        in .in_use?
          # Run from azu dev's dashboard, the port is the app azu dev serves
          return Check.ok("port", "port #{number} is in use by the app azu dev runs") if @env.call("AZU_CONTROL") == "1"
          Check.warn("port", "port #{number} is in use (the application may be running)", "stop the process using it or set PORT")
        in .denied?
          Check.warn("port", "port #{number} cannot be used by this user (ports below 1024 need privileges)", "set PORT to a port above 1023 or run with the needed privileges")
        end
      end

      def docker : Check
        installed = @system.capture("docker", ["--version"], root).try(&.[0].zero?) || false
        return Check.ok("docker", "docker is installed") if installed
        return Check.ok("docker", "docker is not installed (optional)") unless File.exists?(File.join(root, "Dockerfile"))

        Check.warn("docker", "the project has a Dockerfile but docker is not installed", "install Docker to build the image")
      end

      def gitignore : Check
        env_file = File.join(root, ".env")
        return Check.ok("gitignore", "no .env file") unless File.exists?(env_file)

        ignored = git_ignored?
        return Check.fail("gitignore", ".env is tracked by git", "run 'git rm --cached .env' and rotate the secrets in it") if tracked?
        return Check.ok("gitignore", ".env is git-ignored") if ignored

        Check.fail("gitignore", ".env is not git-ignored", "add '.env' to .gitignore")
      end

      # What a coding agent finds in the project: AGENTS.md (optional) and, when `.mcp.json` names a server for
      # azu, whether that server can be started.
      def agents : Check
        server = mcp_command
        if server && !@system.capture("sh", ["-c", %(command -v "$1"), "sh", server], root).try(&.[0].zero?)
          return Check.warn("agents", ".mcp.json starts '#{server}', which was not found", "install it ('azu mcp setup' says how) or remove the entry from .mcp.json")
        end
        if File.exists?(File.join(root, "AGENTS.md"))
          return Check.ok("agents", server ? "AGENTS.md, and .mcp.json starts #{server}" : "AGENTS.md is present")
        end

        Check.ok("agents", "no AGENTS.md (optional: 'azu agents:init' writes one)")
      end

      # -- infrastructure -----------------------------------------------------------------------

      # What the app declares with `Azu.infrastructure`: azu refuses to start in production and staging when one is
      # missing or holds an address of another kind, and warns elsewhere.
      def infrastructure : Check?
        declared = DeclaredInfrastructure.read(root)
        return if declared.empty?
        missing, given = declared.partition { |resource| @env.call(resource.variable).presence.nil? }
        wrong = given.reject { |resource| resource.fits?(@env.call(resource.variable).to_s) }
        return Check.ok("infrastructure", "the app has what it declares: #{declared.join(", ")}") if missing.empty? && wrong.empty?

        message = [] of String
        message << "the app declares what is not set: #{missing.join(", ")}" unless missing.empty?
        message << "the address is of another kind than declared: #{wrong.join(", ")}" unless wrong.empty?
        Check.problem("infrastructure", message.join("; "), "set them in .env or the process environment; see Azu.infrastructure in src/", strict?)
      end

      # -- mail ---------------------------------------------------------------------------------

      # Where mail goes, for a project that loads azu/mail. `MAIL_URL` holds a password or a key: only the name of a
      # transport azu knows is ever printed.
      def mail : Check?
        return unless source_files.any? { |file| File.read(file).matches?(/^\s*require "azu\/mail/m) }
        scheme = @env.call("MAIL_URL").presence.try(&.partition(':').first)
        case scheme
        when nil                     then unsent("MAIL_URL is not set")
        when "log", "memory", "file" then unsent("MAIL_URL is #{scheme}:")
        when "smtp", "smtps"         then Check.ok("mail", "mail goes out over #{scheme} (the server is not tried)")
        when .in?(Mail::PROVIDERS)   then provider(scheme)
        else                              Check.fail("mail", "MAIL_URL does not start with a transport azu knows", "use smtp://user:password@host:587, or see src/initializers/mail.cr")
        end
      end

      private def unsent(reason : String) : Check
        return Check.fail("mail", "#{reason}, so mail would not leave the app and it refuses to start", "set MAIL_URL to smtp://user:password@host:587 or a provider") if strict?
        Check.ok("mail", "#{reason}: mail is recorded, not sent")
      end

      private def provider(scheme : String) : Check
        loaded = source_files.any? { |file| File.read(file).matches?(/^\s*require "azu\/mail\/#{scheme}"/m) }
        return Check.ok("mail", "mail goes out through #{scheme} (the key is not tried)") if loaded
        Check.fail("mail", "MAIL_URL names #{scheme}, which the app does not load", %(add `require "azu/mail/#{scheme}"` to src/initializers/mail.cr))
      end

      # Links in a mail start with PUBLIC_URL; azu raises without it in production and staging.
      def public_url : Check?
        files = source_files + Dir.glob(File.join(root, "public", "templates", "mailers", "**", "*.jinja"))
        return unless files.any? { |file| File.read(file).includes?("absolute_url(") }
        return Check.ok("public_url", "PUBLIC_URL is set") if @env.call("PUBLIC_URL").presence
        return Check.ok("public_url", "PUBLIC_URL is not set: links start with the local address") unless strict?
        Check.fail("public_url", "PUBLIC_URL is not set, and the app builds links with absolute_url", "set PUBLIC_URL=https://your.domain")
      end

      # -- storage ------------------------------------------------------------------------------

      # Where uploaded files go, for a project that loads azu/storage. An address can name a bucket and an endpoint: only
      # the scheme of a service azu knows, or the directory, is printed.
      def storage : Check?
        return unless source_files.any? { |file| File.read(file).matches?(/^\s*require "azu\/storage/m) }
        if strict? && !@env.call("STORAGE_SECRET").presence
          return Check.fail("storage", "STORAGE_SECRET is not set, and the app refuses to start without it when it serves files", "set it to a random value: openssl rand -hex 32")
        end
        scheme, _, place = @env.call("STORAGE_URL").to_s.partition(':')
        case scheme
        when ""                       then default_directory
        when "disk"                   then directory(place.lchop("//"))
        when "memory"                 then strict? ? files_lost("STORAGE_URL is memory:") : Check.ok("storage", "files are kept in memory, until the app stops")
        when .in?(Storage::PROVIDERS) then bucket(scheme)
        else                               Check.fail("storage", "STORAGE_URL does not start with a service azu knows", "use disk:PATH, s3://bucket?region=eu-west-1 or gcs://bucket")
        end
      end

      # The programs azu/storage/variants, previews and analysis run, for a project that loads one of them.
      def storage_programs : Check?
        sources = source_files.map { |file| File.read(file) }
        modules = Storage::MODULES.keys.select { |name| sources.any?(&.matches?(/^\s*require "azu\/storage\/#{name}"/m)) }
        return if modules.empty?
        missing = modules.flat_map { |name| Storage::MODULES[name] }.uniq!.reject do |program|
          program.commands.any? { |command, version| @system.capture(command, [version], root) }
        end
        return Check.ok("storage programs", "the programs of azu/storage/#{modules.join(", ")} are installed") if missing.empty?
        Check.warn("storage programs", "no program for #{missing.map(&.purpose).join(", ")}: the app cannot make or read them here",
          "install #{missing.map(&.package).uniq!.join(" ")} (the names of Debian and Ubuntu), here and where the app runs")
      end

      # -- mailbox ------------------------------------------------------------------------------

      # As azu's boot check: a sender for the addresses below `Azu::Mailbox.app`, whose passwords are not short.
      MAILBOX_PASSWORDS = %w[MAILBOX_RELAY_PASSWORD MAILBOX_POSTMARK_PASSWORD MAILBOX_SENDGRID_PASSWORD]
      MAILBOX_SENDERS   = MAILBOX_PASSWORDS + %w[MAILBOX_MAILGUN_SIGNING_KEY MAILBOX_SES_TOPIC]
      MAILBOX_MIN_SIZE  = 20

      # Whether the mail others send to the app gets in and is processed, for a project that loads azu/mailbox.
      def mailbox : Check?
        return unless Mailbox.installed?(root)
        code = source_files.map { |file| File.read_lines(file).reject(&.lstrip.starts_with?('#')).join('\n') }
        (mailbox_senders if code.any?(&.includes?("Azu::Mailbox.app"))) || mailbox_processing(code) || Check.ok("mailbox", "mails are taken in, routed and queued")
      end

      private def mailbox_senders : Check?
        short = MAILBOX_PASSWORDS.find { |name| @env.call(name).presence.try { |value| value.size < MAILBOX_MIN_SIZE } } if strict?
        return Check.fail("mailbox", "#{short} is shorter than #{MAILBOX_MIN_SIZE} characters, and the app refuses to start with it", "set it to a random value: openssl rand -hex 24") if short
        return if MAILBOX_SENDERS.any? { |name| @env.call(name).presence }
        Check.problem("mailbox", "nobody may send the app a mail#{", so it refuses to start" if strict?}", "set one of #{MAILBOX_SENDERS.join(", ")}", strict?)
      end

      private def mailbox_processing(code : Array(String)) : Check?
        unless code.any?(&.matches?(/^\s*(?:\w+\.)*route\b.*\bto:/m))
          return Check.warn("mailbox", "the app has no routes for its mail", "azu generate mailbox Support support@example.com")
        end
        return if code.any?(&.matches?(/^\s*require "azu\/mailbox\/joobq"/m))
        Check.warn("mailbox", "mails are kept, but no job processes them", "azu generate joobq, shards install, then azu mailbox:install --force")
      end

      private def default_directory : Check
        strict? ? files_lost("STORAGE_URL is not set") : directory("storage")
      end

      private def files_lost(reason : String) : Check
        Check.fail("storage", "#{reason}, so uploaded files could be lost and the app refuses to start", "set STORAGE_URL to s3://bucket?region=eu-west-1, gcs://bucket, or disk:/path on a volume")
      end

      # The app makes the directory with its first file, so the nearest one that exists has to be writable.
      private def directory(path : String) : Check
        return Check.fail("storage", "STORAGE_URL names no directory", "use disk:PATH") if path.blank?
        target = Path[path].expand(root)
        nearest = target
        until File.exists?(nearest)
          nearest = nearest.parent
        end
        if !File.directory?(nearest)
          Check.fail("storage", "files go to #{path}, but #{nearest} is not a directory", "use another directory in STORAGE_URL")
        elsif !File::Info.writable?(nearest)
          Check.fail("storage", "files go to #{path}, which cannot be written", "give the user that runs the app the right to write to #{nearest}")
        else
          Check.ok("storage", "files are kept in #{path}")
        end
      end

      private def bucket(scheme : String) : Check
        loaded = source_files.any? { |file| File.read(file).matches?(/^\s*require "azu\/storage\/#{scheme}"/m) }
        return Check.ok("storage", "files are kept in a bucket (#{scheme}; it is not tried)") if loaded
        Check.fail("storage", "STORAGE_URL names #{scheme}, which the app does not load", %(add `require "azu/storage/#{scheme}"` to #{Storage::INITIALIZER}))
      end

      private def strict? : Bool
        environment_name.in?("production", "staging")
      end

      private def source_files : Array(String)
        Dir.glob(File.join(root, "src", "**", "*.cr"))
      end

      # What a project with a desktop window needs to build it.
      def native : Array(Check)
        return [] of Check unless NativeApp.present?(root)
        [rust, node, webkit].compact
      end

      private def rust : Check
        result = @system.capture("cargo", ["--version"], root)
        return Check.ok("rust", result[1].strip) if result && result[0].zero?
        Check.fail("rust", "cargo was not found, and the desktop window is a Rust program", "install Rust: https://rustup.rs")
      end

      private def node : Check
        result = @system.capture("node", ["--version"], root)
        return Check.fail("node", "node was not found, and it runs the bundler", "install Node.js: https://nodejs.org") unless result && result[0].zero?
        return Check.ok("node", "Node.js #{result[1].strip}") if File.exists?(File.join(root, "node_modules/.bin/tauri"))
        Check.warn("node", "the desktop bundler is not installed", "npm install")
      end

      private def webkit : Check?
        {% if flag?(:linux) %}
          result = @system.capture("pkg-config", ["--modversion", "webkit2gtk-4.1"], root)
          return Check.ok("webkit", "WebKitGTK #{result[1].strip}") if result && result[0].zero?
          Check.fail("webkit", "WebKitGTK 4.1's development files were not found", "on Debian and Ubuntu: apt install libwebkit2gtk-4.1-dev")
        {% end %}
      end

      private def mcp_command : String?
        path = File.join(root, ".mcp.json")
        return unless File.exists?(path)

        JSON.parse(File.read(path)).dig?("mcpServers", "azu", "command").try(&.as_s?).presence
      rescue JSON::ParseException
        nil
      end

      private def git_ignored? : Bool
        result = @system.capture("git", ["check-ignore", "-q", ".env"], root)
        return result[0].zero? if result && result[0] != 128

        gitignore = File.join(root, ".gitignore")
        File.exists?(gitignore) && File.read(gitignore).lines.any?(&.strip.in?(".env", "/.env"))
      end

      private def tracked? : Bool
        result = @system.capture("git", ["ls-files", "--error-unmatch", ".env"], root)
        !!result && result[0].zero?
      end

      private def shard_yml : YAML::Any?
        path = File.join(root, "shard.yml")
        File.exists?(path) ? YAML.parse(File.read(path)) : nil
      rescue YAML::ParseException
        nil
      end
    end
  end
end
