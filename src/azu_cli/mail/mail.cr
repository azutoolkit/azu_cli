require "json"
require "../scratch_file"

module AzuCLI
  # Mail previews (azu/mail's `Azu::Mail::Preview`): `azu mail:preview` compiles and loads the application (its server is
  # not started) with a small script that lists the previews or builds one, and writes one JSON document.
  module Mail
    # The file an azu with previews installs.
    MODULE = "lib/azu/src/azu/mail/preview.cr"
    # The providers whose transport the app requires itself (`require "azu/mail/postmark"`).
    PROVIDERS = %w[postmark resend sendgrid ses]
    # The variable that names the preview, and the one naming the file the script writes its answer to.
    NAME   = "AZU_MAIL_PREVIEW"
    OUTPUT = "AZU_MAIL_OUTPUT"

    alias Runner = Proc(String, Array(String), Hash(String, String?)?, {String, Int32})

    class Error < Exception
    end

    def self.available?(dir : String = ".") : Bool
      File.exists?(File.join(dir, MODULE))
    end

    def self.script(app_file : String) : String
      <<-CRYSTAL
        require "json"
        require #{app_file.inspect}
        require "azu/mail"

        def __azu_mail_answer(name : String?) : String
          previews = Azu::Instrumentation.mail_previews.try(&.call) || [] of Azu::Instrumentation::MailPreview
          return {ok: true, previews: previews.map(&.name)}.to_json unless name
          preview = previews.find { |candidate| candidate.name == name }
          return {ok: false, error: "There is no preview \#{name}", previews: previews.map(&.name)}.to_json unless preview
          content = preview.build.call
          {ok: true, preview: {name: name, headers: content.headers.map { |(key, value)| {name: key, value: value} },
                               html: content.html, text: content.text, problem: content.problem,
                               attachments: content.attachments.map { |(file, type, size)| {filename: file, content_type: type, bytes: size} }}}.to_json
        rescue ex
          {ok: false, error: "\#{name} raised \#{ex.class}: \#{ex.message}"}.to_json
        end

        File.write(ENV["#{OUTPUT}"], __azu_mail_answer(ENV["#{NAME}"]?))
        CRYSTAL
    end

    # Runs the script from the project directory: the names of the previews, or the preview called *name*.
    def self.call(app_file : String, name : String?, runner : Runner, dir : String = Dir.current) : JSON::Any
      raise Error.new("#{app_file} does not exist") unless File.exists?(File.join(dir, app_file))
      ScratchFile.with("tmp_mail_", script(app_file), dir) do |path|
        report = "#{path}.json"
        begin
          output, code = runner.call("crystal", ["run", path], {NAME => name, OUTPUT => report} of String => String?)
          unless code.zero? && File.exists?(report)
            raise Error.new("the application could not be loaded to read its mail previews:\n#{output.lines.last(20).join('\n')}")
          end
          answer(File.read(report))
        ensure
          File.delete?(report)
        end
      end
    end

    def self.answer(content : String) : JSON::Any
      document = JSON.parse(content)
      return document if document["ok"]?.try(&.as_bool?)
      known = document["previews"]?.try(&.as_a?).try(&.map(&.as_s))
      raise Error.new([document["error"]?.try(&.as_s?) || "the preview failed", known.try { |names| "Previews: #{names.join(", ")}" unless names.empty? }].compact.join(". "))
    rescue ex : JSON::ParseException
      raise Error.new("the application's answer is not valid JSON: #{ex.message}")
    end

    # A preview as a person reads it: the headers, the attachments and what is wrong with it, then the body.
    def self.details(preview : JSON::Any, body : String?) : Array(String)
      lines = preview["headers"].as_a.map { |header| "#{header["name"].as_s}: #{header["value"].as_s}" }
      preview["attachments"].as_a.each { |file| lines << "Attachment: #{file["filename"].as_s} (#{file["content_type"].as_s}, #{file["bytes"].as_i64} bytes)" }
      preview["problem"]?.try(&.as_s?).try { |problem| lines << "Cannot be sent: #{problem}" }
      lines << ""
      body ? lines.concat(body.lines) : lines
    end
  end
end
