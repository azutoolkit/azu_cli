require "json"
require "./documents"

module AzuCLI::Remote
  # What `azu connect` and `azu approve` need not ask twice: the person's name and key, the apps they went to, and approvals
  # that are not over. None of it is a secret: an approval is worth nothing without the SSH key it names. It is in
  # `$XDG_STATE_HOME/azu/dashboard.json`, for its owner only. A file that cannot be read is an empty one.
  class Memory
    KEPT = 20

    # How an app was reached.
    struct App
      include JSON::Serializable

      # The deployment's own address, which approvals are for.
      getter url : String
      getter name : String
      getter ssh : String?
      # The listener's address, in place of `ssh`.
      getter address : String?
      getter port : Int32

      def initialize(@url, @name, @ssh, @address, @port)
      end

      def way : String
        ssh || address || ""
      end

      # Whether a person means this one.
      def called?(text : String) : Bool
        {name, url, way, url.partition("://")[2]}.any? { |known| known.compare(text, case_insensitive: true).zero? }
      end

      # The file could have been changed by hand, and this is shown.
      def sound? : Bool
        url.matches?(Documents::ADDRESS) && Documents.shown?(name, Documents::MAX_NAME) && Documents.shown?(way) && (ssh.nil? != address.nil?)
      end
    end

    private class Kept
      include JSON::Serializable

      property name : String? = nil
      property key : String? = nil
      property apps = [] of App
      # Texts of approvals: the ones this person was given, and the ones they gave.
      property received = [] of String
      property given = [] of String

      def initialize
      end
    end

    getter path : String

    def self.default_path : String
      base = ENV["XDG_STATE_HOME"]?.presence || File.join(ENV["HOME"]?.presence || Dir.tempdir, ".local", "state")
      File.join(base, "azu", "dashboard.json")
    end

    def initialize(@path : String = Memory.default_path)
    end

    private getter kept : Kept do
      Kept.from_json(File.read(path))
    rescue IO::Error | JSON::ParseException
      Kept.new
    end

    def name : String?
      kept.name.try { |name| name if Documents.shown?(name, Documents::MAX_NAME) }.presence
    end

    def key : String?
      kept.key.presence
    end

    # The last one used comes first.
    def apps : Array(App)
      kept.apps.select(&.sound?)
    end

    def remember(name : String? = nil, key : String? = nil) : Nil
      change do |kept|
        kept.name = name if name
        kept.key = File.expand_path(key) if key
      end
    end

    def remember(app : App) : Nil
      change { |kept| kept.apps = [app].concat(kept.apps.reject { |other| other.url == app.url && other.way == app.way }).first(KEPT) }
    end

    # An approval of this deployment for this key that is not over.
    def received(url : String, key : String, now : Time) : Documents::Signed?
      read(kept.received).find { |signed| signed.approval.url == url && signed.approval.key == key && signed.ends_at > now }
    end

    def receive(signed : Documents::Signed) : Nil
      change { |kept| kept.received = current(kept.received, signed) }
    end

    def given(now : Time = Time.utc) : Array(Documents::Signed)
      read(kept.given).select { |signed| signed.ends_at > now }
    end

    def give(signed : Documents::Signed) : Nil
      change { |kept| kept.given = current(kept.given, signed) }
    end

    # The app does not take it any more, or it was taken back.
    def forget(signed : Documents::Signed) : Nil
      change do |kept|
        kept.received = kept.received - [signed.to_text]
        kept.given = kept.given - [signed.to_text]
      end
    end

    private def current(texts : Array(String), signed : Documents::Signed) : Array(String)
      others = read(texts).select { |other| other.ends_at > Time.utc && other.id != signed.id }.map(&.to_text)
      [signed.to_text].concat(others).first(KEPT)
    end

    private def read(texts : Array(String)) : Array(Documents::Signed)
      texts.compact_map do |text|
        Documents::Signed.read(text)
      rescue Documents::Malformed
        nil
      end
    end

    # What cannot be kept is asked again: no reason to stop.
    private def change(& : Kept ->) : Nil
      yield kept
      Dir.mkdir_p(File.dirname(path), 0o700)
      partial = "#{path}.#{Random::Secure.hex(4)}"
      File.open(partial, "w", 0o600, &.print(kept.to_json))
      File.rename(partial, path)
    rescue IO::Error
      partial.try { |file| File.delete?(file) }
    end
  end
end
