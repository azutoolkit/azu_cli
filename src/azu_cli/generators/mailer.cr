module AzuCLI
  module Generate
    # `azu generate mailer User welcome password_reset`: an `Azu::Mailer` (azu's `require "azu/mail"`), one
    # method and one pair of Jinja templates per email, and the initializer that loads mail.
    #
    #   src/mailers/user_mailer.cr
    #   public/templates/mailers/user/welcome.html.jinja
    #   public/templates/mailers/user/welcome.text.jinja
    #   src/initializers/mail.cr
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

      # *name* is `User` or `UserMailer`; *async* adds the `deliver_later` notes (the project has JoobQ).
      def initialize(name : String, methods : Array(String) = [] of String, @async : Bool = true)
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

      # Path => content of everything the generator writes, the initializer aside.
      def files : Hash(String, String)
        files = {"src/mailers/#{snake_case_name}.cr" => mailer_source}
        methods.each do |method|
          files["public/templates/#{template_folder}/#{method}.html.jinja"] = html_template(method)
          files["public/templates/#{template_folder}/#{method}.text.jinja"] = text_template(method)
        end
        files
      end

      # Writes the files below *output_dir* and returns the paths written. Refuses to replace a file unless
      # *force*. The initializer is written once and left alone after that.
      def render(output_dir : String, force : Bool = false) : Array(String)
        files = self.files
        existing = files.keys.select { |path| File.exists?(File.join(output_dir, path)) }
        raise ArgumentError.new("#{existing.join(", ")} already exist#{existing.size == 1 ? "s" : ""}: pass --force to replace") unless existing.empty? || force

        files[INITIALIZER] = initializer_source unless File.exists?(File.join(output_dir, INITIALIZER))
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

      def html_template(method : String) : String
        <<-JINJA
          <!doctype html>
          <html>
            <body>
              <h1>#{subject(method)}</h1>
              <p>This message was sent to {{ email }}.</p>
            </body>
          </html>

          JINJA
      end

      def text_template(method : String) : String
        <<-JINJA
          #{subject(method)}

          This message was sent to {{ email }}.

          JINJA
      end

      def initializer_source : String
        <<-CRYSTAL
          # Mail: where it goes is MAIL_URL (smtp://user:password@host:587, smtps://..., log: or memory:) and who
          # it is from is MAIL_FROM. Without MAIL_URL mail is written to the log in development, kept in memory
          # in tests (Azu::Mail.deliveries), and a production boot is refused.
          require "azu/mail"
          #{async? ? %(# Queued delivery (`deliver_later`): uncomment, and add to the JoobQ configuration\n#   queue "mail", 2, Azu::Mail::DeliveryJob\n# require "azu/mail/joobq") : "# Queued delivery (`deliver_later`) needs JoobQ: azu generate joobq"}

          CRYSTAL
      end
    end
  end
end
