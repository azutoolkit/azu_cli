require "semantic_version"
require "./system"

module AzuCLI
  module SelfUpdate
    # An update that could not be made; the message is for the person who asked for it.
    class Error < Exception
    end

    # The releases of the CLI on GitHub: their versions and the files attached to them.
    module Release
      REPOSITORY = "https://github.com/azutoolkit/azu_cli"
      LATEST     = "#{REPOSITORY}/releases/latest"
      CHECKSUMS  = "SHA256SUMS"

      VERSION_FORMAT = /\A(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)\z/
      TAG_URL        = %r{\Ahttps://github\.com/[\w.-]+/[\w.-]+/releases/tag/v([\d.]+)\z}

      # curl, not the standard library's client: it goes through the proxies of the environment, and finds the
      # certificates of the system, which a static binary cannot rely on.
      CURL = ["--silent", "--show-error", "--location", "--proto", "=https", "--proto-redir", "=https"]

      # The release archive for the system this binary was built for; nil when releases have none for it.
      PLATFORM_ASSET = {% begin %}
        {% os = flag?(:darwin) ? "darwin" : (flag?(:linux) ? "linux" : nil) %}
        {% cpu = flag?(:x86_64) ? "x86_64" : (flag?(:aarch64) ? "arm64" : nil) %}
        {% if os && cpu %} {{ "azu-#{os.id}-#{cpu.id}.tar.gz" }} {% else %} nil {% end %}
      {% end %}

      # `v0.1.90` or `0.1.90` as `0.1.90`; nil for anything else.
      def self.parse_version(text : String) : String?
        version = text.strip.lchop('v')
        version if version.matches?(VERSION_FORMAT)
      end

      # The version in the address `releases/latest` leads to.
      def self.version_from(url : String) : String?
        TAG_URL.match(url.strip).try { |match| parse_version(match[1]) }
      end

      def self.newer?(candidate : String, current : String) : Bool
        SemanticVersion.parse(candidate) > SemanticVersion.parse(current)
      end

      # Prints the address `releases/latest` leads to. It is a page, not the API, which limits anonymous requests.
      def self.latest_arguments(seconds : Int32) : Array(String)
        CURL + ["--head", "--max-time", seconds.to_s, "--output", "/dev/null", "--write-out", "%{url_effective}", LATEST]
      end

      def self.latest(system : System) : String
        outcome = system.run("curl", latest_arguments(20)) || raise Error.new(CURL_MISSING)
        raise Error.new("Could not reach GitHub: #{outcome.reason}") unless outcome.success?
        version_from(outcome.output) || raise Error.new("GitHub did not name a latest release (#{LATEST})")
      end

      CURL_MISSING = "curl was not found: azu update downloads with it. Install curl and try again."

      # Downloads a file of the release to `path`. False when the release does not have it.
      def self.download(system : System, version : String, name : String, path : String) : Bool
        arguments = CURL + ["--fail", "--retry", "2", "--connect-timeout", "20", "--max-time", "900",
                            "--output", path, "--write-out", "%{http_code}", "#{REPOSITORY}/releases/download/v#{version}/#{name}"]
        outcome = system.run("curl", arguments) || raise Error.new(CURL_MISSING)
        return true if outcome.success?
        return false if outcome.output.strip == "404"
        raise Error.new("Could not download #{name}: #{outcome.reason}")
      end

      # The SHA-256 listed for `name` in a SHA256SUMS file ("<hex>  <name>" lines).
      def self.checksum(sums : String, name : String) : String?
        sums.each_line do |line|
          digest, _, file = line.strip.partition(/\s+\*?/)
          return digest.downcase if file == name && digest.matches?(/\A[0-9a-fA-F]{64}\z/)
        end
        nil
      end
    end
  end
end
