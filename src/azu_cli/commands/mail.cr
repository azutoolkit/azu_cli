require "json"
require "./base"
require "./verify"
require "../mail/mail"
require "../utils"

module AzuCLI
  module Commands
    # Lists the app's mail previews, or builds one: to the terminal, or its body to a file.
    class MailPreview < Base
      property runner : Mail::Runner = Verify::DEFAULT_RUNNER
      @part : String? = nil
      @output : String? = nil

      def initialize
        super("mail:preview", "List the app's mail previews (azu/mail), or build one")
      end

      def native_json? : Bool
        true
      end

      protected def usage_arguments : String
        "[preview] [options]"
      end

      protected def options(parser : OptionParser) : Nil
        parser.on("--part PART", "The body to show: text or html (default: text when the mail has one)") do |value|
          raise ArgumentError.new("--part must be text or html (got #{value})") unless value.in?("text", "html")
          @part = value
        end
        parser.on("--output FILE", "Write the body to FILE, replacing it") do |value|
          raise ArgumentError.new("--output needs a file name") if value.blank?
          @output = value
        end
      end

      def execute : Result
        return usage_error("mail:preview takes one preview (got #{positional.join(" ")})") if positional.size > 1
        name = positional.first?
        return usage_error("--part and --output need the name of a preview") if name.nil? && (@part || @output)
        unless Mail.available?
          return Result.error("The installed azu has no mail previews (#{Mail::MODULE} is missing): update azu (`shards update azu`)")
        end

        answer = Mail.call("./src/#{Utils.project_name}.cr", name, runner)
        name ? show(answer["preview"]) : list(answer["previews"].as_a.map(&.as_s))
      rescue ex : Mail::Error
        Result.error(ex.message || "the previews could not be read")
      end

      private def list(names : Array(String)) : Result
        if json?
          stdout.puts({v: 1, previews: names}.to_json)
        else
          stdout.puts "No previews: azu generate mailer writes them to src/mailers/previews" if names.empty?
          names.each { |name| stdout.puts name }
        end
        success
      end

      private def show(preview : JSON::Any) : Result
        part = @part || (preview["text"].as_s? ? "text" : "html")
        body = preview[part].as_s?
        return Result.error("#{preview["name"].as_s} has no #{part} body") if body.nil? && (@part || @output)
        if (path = @output) && body
          File.write(path, body)
          Logger.info("Wrote the #{part} body to #{path}")
        end

        if json?
          stdout.puts({v: 1, preview: preview}.to_json)
        else
          Mail.details(preview, @output ? nil : body).each { |line| stdout.puts line }
        end
        success
      rescue ex : File::Error
        Result.error("The body was not written: #{ex.message}")
      end

      protected def help_notes : String
        <<-HELP
          Compiles and loads src/<project>.cr (the server is not started). A preview is a method of an
          Azu::Mail::Preview class, src/mailers/previews/ in a generated project, and is named like
          UserMailer#welcome. Nothing is sent. In development the Mail tab of /dev-dashboard shows the same.

          With --json stdout is one document: {v, previews: [name]}, or {v, preview: {name, headers: [{name,
          value}], html, text, problem, attachments: [{filename, content_type, bytes}]}}.

          Exit codes: 0 done, 1 no such preview, it raised, or the app could not be loaded, 2 invalid usage.
          HELP
      end

      def examples : Array(String)
        ["azu mail:preview", "azu mail:preview 'UserMailer#welcome'", "azu mail:preview 'UserMailer#welcome' --part html --output welcome.html"]
      end
    end
  end
end
