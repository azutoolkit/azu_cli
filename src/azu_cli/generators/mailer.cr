module AzuCLI
  module Generate
    # `azu generate mailer User welcome password_reset`: an `Azu::Mailer` (azu's `require "azu/mail"`), one
    # method and one pair of Jinja templates per email, and the initializer that loads mail.
    #
    #   src/mailers/user_mailer.cr
    #   public/templates/mailers/user/welcome.html.jinja
    #   public/templates/mailers/user/welcome.text.jinja
    #   src/mailers/previews/user_mailer_preview.cr      with an azu that has mail previews
    #   spec/mailers/user_mailer_spec.cr
    #
    # and, once for all mailers, `public/templates/mailers/layout.{html,text}.jinja` and `src/initializers/mail.cr`.
    class Mailer
      OUTPUT_DIR  = "."
      INITIALIZER = "src/initializers/mail.cr"
      NAME        = /\A[A-Za-z][A-Za-z0-9_]*\z/
      ACTION      = /\A[a-z][a-z0-9_]*\z/
      # Methods an `Azu::Mailer` already has, and Crystal keywords a method cannot be named.
      RESERVED = %w[mail initialize default default_from default_reply_to class def end if unless else elsif case when
        while until do begin rescue ensure return next break yield self super nil true false in of then require
        include extend module struct enum alias macro fun lib union abstract private protected typeof sizeof select]

      getter name : String
      getter methods : Array(String)
      getter snake_case_name : String
      getter camel_case_name : String
      getter? async : Bool
      getter? previews : Bool

      # *name* is `User` or `UserMailer`; *async* adds the `deliver_later` notes (the project has JoobQ); *previews* is
      # whether the project's azu has `Azu::Mail::Preview`.
      def initialize(name : String, methods : Array(String) = [] of String, @async : Bool = true, @previews : Bool = true)
        raise ArgumentError.new("#{name.inspect} is not a mailer name: letters, digits and underscores, starting with a letter") unless name.matches?(NAME)
        base = name.underscore.chomp("_mailer").chomp("mailer").presence || raise ArgumentError.new("Name the mailer after what it mails about, for example `User`")
        @name = name
        @snake_case_name = "#{base}_mailer"
        @camel_case_name = @snake_case_name.camelcase
        @methods = methods.empty? ? ["welcome"] : methods.uniq
        @methods.each do |method|
          raise ArgumentError.new("#{method.inspect} is not an email name: lower case letters, digits and underscores, starting with a letter") unless method.matches?(ACTION)
          raise ArgumentError.new("#{method} cannot be an email name: it is a Crystal keyword or a method every mailer has") if RESERVED.includes?(method)
        end
      end

      # The folder of this mailer's templates below `public/templates`.
      def template_folder : String
        "mailers/#{snake_case_name.chomp("_mailer")}"
      end

      def subject(method : String) : String
        method.split('_').join(' ').capitalize
      end

      # Path => content of what belongs to this mailer.
      def files : Hash(String, String)
        files = {"src/mailers/#{snake_case_name}.cr" => mailer_source}
        methods.each do |method|
          files["public/templates/#{template_folder}/#{method}.html.jinja"] = html_template(method)
          files["public/templates/#{template_folder}/#{method}.text.jinja"] = text_template(method)
        end
        files["src/mailers/previews/#{snake_case_name}_preview.cr"] = preview_source if previews?
        files["spec/mailers/#{snake_case_name}_spec.cr"] = spec_source
        files
      end

      # Path => content of what all mailers share.
      def shared_files : Hash(String, String)
        {"public/templates/mailers/layout.html.jinja" => HTML_LAYOUT,
         "public/templates/mailers/layout.text.jinja" => TEXT_LAYOUT,
         INITIALIZER                                  => initializer_source}
      end

      # Writes the files below *output_dir* and returns the paths written. Refuses to replace a file unless
      # *force*. What all mailers share is written once and left alone after that.
      def render(output_dir : String, force : Bool = false) : Array(String)
        files = self.files
        existing = files.keys.select { |path| File.exists?(File.join(output_dir, path)) }
        raise ArgumentError.new("#{existing.join(", ")} already exist#{existing.size == 1 ? "s" : ""}: pass --force to replace") unless existing.empty? || force

        shared_files.each { |path, content| files[path] = content unless File.exists?(File.join(output_dir, path)) }
        files.each do |path, content|
          target = File.join(output_dir, path)
          Dir.mkdir_p(File.dirname(target))
          File.write(target, content)
        end
        files.keys
      end

      def mailer_source : String
        String.build do |io|
          io << "# Emails about " << snake_case_name.chomp("_mailer").tr("_", " ") << ". Each method builds a message from the templates in\n"
          io << "# public/templates/" << template_folder << "/ (`<email>.html.jinja` and `<email>.text.jinja`).\n#\n"
          io << "#   " << camel_case_name << ".new." << methods.first << "(\"ada@example.com\").deliver\n"
          io << "#   " << camel_case_name << ".new." << methods.first << "(\"ada@example.com\").deliver_later # needs azu/mail/joobq\n" if async?
          io << "#\n# The sender is MAIL_FROM unless a `default from:` line names one here.\n"
          io << "class " << camel_case_name << " < Azu::Mailer\n"
          methods.each_with_index do |method, index|
            io << '\n' unless index.zero?
            io << "  def " << method << "(to : String) : Azu::Mail::Message\n"
            io << "    mail to: to, subject: " << subject(method).inspect << ", template: " << "#{template_folder}/#{method}".inspect << ", data: {email: to}\n"
            io << "  end\n"
          end
          io << "end\n"
        end
      end

      # Example messages for the dev dashboard's Mail tab and `azu mail:preview`.
      def preview_source : String
        String.build do |io|
          io << "# What " << camel_case_name << " sends, with example data: see the Mail tab of /dev-dashboard, or `azu mail:preview`.\n"
          io << "# A preview returns the message and never delivers it.\n"
          io << "class " << camel_case_name << "Preview < Azu::Mail::Preview\n"
          methods.each_with_index do |method, index|
            io << '\n' unless index.zero?
            io << "  def " << method << " : Azu::Mail::Message\n"
            io << "    " << camel_case_name << ".new." << method << "(\"ada@example.com\")\n"
            io << "  end\n"
          end
          io << "end\n"
        end
      end

      def spec_source : String
        String.build do |io|
          io << "require \"../spec_helper\"\n\n"
          io << "describe " << camel_case_name << " do\n"
          methods.each_with_index do |method, index|
            io << '\n' unless index.zero?
            io << "  it \"builds the " << method.tr("_", " ") << " email\" do\n"
            io << "    message = " << camel_case_name << ".new." << method << "(\"ada@example.com\")\n"
            io << "    message.to.map(&.email).should eq [\"ada@example.com\"]\n"
            io << "    message.subject.should eq " << subject(method).inspect << "\n"
            io << "    message.html.to_s.should contain \"ada@example.com\"\n"
            io << "    message.text.to_s.should contain \"ada@example.com\"\n"
            io << "  end\n"
          end
          io << "end\n"
        end
      end

      HTML_LAYOUT = <<-JINJA
        <!doctype html>
        <html lang="en">
          <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width">
          </head>
          <body style="margin: 0 auto; padding: 24px; max-width: 600px; font-family: sans-serif; line-height: 1.5">
        {% block content %}{% endblock %}
          </body>
        </html>

        JINJA

      TEXT_LAYOUT = "{% block content %}{% endblock %}\n"

      def html_template(method : String) : String
        <<-JINJA
          {% extends "mailers/layout.html.jinja" %}
          {% block content %}
              <h1>#{subject(method)}</h1>
              <p>This message was sent to {{ email }}.</p>
          {% endblock %}

          JINJA
      end

      def text_template(method : String) : String
        <<-JINJA
          {% extends "mailers/layout.text.jinja" %}
          {% block content %}#{subject(method)}

          This message was sent to {{ email }}.
          {% endblock %}

          JINJA
      end

      PROVIDER_NOTES = <<-CRYSTAL
        # A provider's HTTP API instead of SMTP: uncomment one, and set MAIL_URL=postmark:TOKEN, resend:KEY, sendgrid:KEY or ses:REGION
        # require "azu/mail/postmark"
        # require "azu/mail/resend"
        # require "azu/mail/sendgrid"
        # require "azu/mail/ses"

        CRYSTAL

      def initializer_source : String
        <<-CRYSTAL
          # Mail: where it goes is MAIL_URL (smtp://user:password@host:587, smtps://..., log:, file:tmp/mails or
          # memory:) and who it is from is MAIL_FROM. Without MAIL_URL mail is written to the log in development, kept in memory
          # in tests (Azu::Mail.deliveries), and a production boot is refused.
          require "azu/mail"
          #{PROVIDER_NOTES if previews?}#{async? ? %(# Queued delivery (`deliver_later`): uncomment, and add to the JoobQ configuration\n#   queue "mail", 2, Azu::Mail::DeliveryJob\n# require "azu/mail/joobq") : "# Queued delivery (`deliver_later`) needs JoobQ: azu generate joobq"}

          CRYSTAL
      end
    end
  end
end
