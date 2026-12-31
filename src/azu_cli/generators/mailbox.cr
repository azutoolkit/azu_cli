require "./app_wiring"
require "../mailbox/mailbox"

module AzuCLI
  module Generate
    # `azu generate mailbox Support support@example.com`: what the app does with the mail to an address (azu's
    # `Azu::Mailbox::Base`), and the route that brings it there.
    #
    #   src/mailboxes/support_mailbox.cr
    #   spec/mailboxes/support_mailbox_spec.cr
    #   spec/support/inbound_mail.cr   (once)
    class Mailbox < AppFiles
      ADDRESS = /\A[a-z0-9_%+=&~-]+(?:\.[a-z0-9_%+=&~-]+)*@[a-z0-9-]+(?:\.[a-z0-9-]+)+\z/
      ROUTE   = /^\s*route\s*\(?\s*"([^"]+)"\s*,\s*to:\s*([\w:]+)/
      ROUTING = /^Azu::Mailbox\.routing do\n(?:.*\n)*?end$/m
      SUPPORT = "spec/support/inbound_mail.cr"

      getter snake_case_name : String
      getter addresses : Array(String)

      # Without *addresses* it gets one made of its name.
      def initialize(name : String, addresses : Array(String), app_module : String, root : String = ".")
        super(app_module)
        @snake_case_name = name.underscore.chomp("mailbox").chomp('_').presence || raise ArgumentError.new("Name the mailbox after what it takes, for example `Support`")
        @addresses = addresses.map(&.downcase)
        if bad = @addresses.find { |address| !address.matches?(ADDRESS) }
          raise ArgumentError.new("#{bad.inspect} is not an address: name the ones whose mail it takes, for example support@example.com")
        end
        raise ArgumentError.new("An address is there twice: #{@addresses.join(", ")}") if @addresses.uniq.size != @addresses.size
        @addresses = ["#{@snake_case_name.tr("_", "-")}@example.com"] if @addresses.empty?
        refuse_taken(root)
      end

      def class_name : String
        "#{snake_case_name}_mailbox".camelcase
      end

      def constant : String
        "#{app_module}::#{class_name}"
      end

      def files : Hash(String, String)
        {
          "src/mailboxes/#{snake_case_name}_mailbox.cr"       => source,
          "spec/mailboxes/#{snake_case_name}_mailbox_spec.cr" => spec_source,
        }
      end

      protected def wire(wiring : AppWiring) : Nil
        wiring.file(SUPPORT, support_source)
        lines = addresses.map { |address| "  route #{address.inspect}, to: #{constant}\n" }
        wiring.edit(AzuCLI::Mailbox::ROUTES, "Add to the block of `Azu::Mailbox.routing`:\n#{lines.join.rstrip}") do |file|
          file.sub(ROUTING) { |block| insert(block, lines) } if file.matches?(ROUTING)
        end
      end

      # Above the route for every mail, which would take these too.
      private def insert(block : String, lines : Array(String)) : String
        kept = block.lines(chomp: false)
        missing = lines.reject { |line| kept.any? { |existing| existing.strip == line.strip } }
        place = kept.index(&.matches?(/^\s*route\s*\(?\s*:all\b/)) || kept.size - 1
        (kept[0...place] + missing + kept[place..]).join
      end

      # The first route that fits wins, so a second one for an address would never get a mail.
      private def refuse_taken(root : String) : Nil
        path = File.join(root, AzuCLI::Mailbox::ROUTES)
        return unless File.exists?(path)
        File.read(path).each_line do |line|
          next unless (route = line.match(ROUTE)) && addresses.includes?(route[1].downcase) && route[2] != constant
          raise ArgumentError.new("Mail to #{route[1].downcase} goes to #{route[2]} already (#{AzuCLI::Mailbox::ROUTES})")
        end
      end

      def source : String
        <<-CRYSTAL
          module #{app_module}
            # What the app does with mail to #{addresses.join(", ")} (src/mailboxes/routes.cr).
            class #{class_name} < Azu::Mailbox::Base
              # Methods to call first. `bounced!` in one turns the mail down, `bounce_with(message)` also answers it.
              # before_processing :known_sender

              # `mail` has `from`, `subject`, `text`, `html` and `attachments`. Anyone can write any sender: do not take `from` as
              # proof of who wrote. When this raises, the mail is processed again, so put what may happen once in a transaction
              # at the end.
              def process : Nil
                Log.info { "#{title(snake_case_name)} mail \#{inbound_email.id} came: say what to do with it in src/mailboxes/#{snake_case_name}_mailbox.cr" }
              end
            end
          end

          CRYSTAL
      end

      def spec_source : String
        <<-CRYSTAL
          require "../spec_helper"
          require "../support/inbound_mail"

          describe #{constant} do
            it "takes the mail to #{addresses.first}" do
              mailbox_for(inbound_mail(to: #{addresses.first.inspect})).should eq "#{constant}"
            end

            it "processes a mail" do
              mailbox = #{constant}.new(inbound_mail(to: #{addresses.first.inspect}, subject: "Hello", text: "Hi"))
              mailbox.process
              mailbox.mail.subject.should eq "Hello"
              mailbox.bounced?.should be_false
            end
          end

          CRYSTAL
      end

      def support_source : String
        <<-'CRYSTAL'
          # Mails for the specs of the mailboxes, without a database and without a job.

          # Has the raw messages `inbound_mail` made, and the database's for every other mail.
          class SpecMails < Azu::Mailbox::Sources::Table
            getter raw = {} of String => Bytes

            def read?(email : Azu::Mailbox::InboundEmail) : Bytes?
              raw[email.checksum]? || super
            end
          end

          SPEC_MAILS = SpecMails.new

          def inbound_mail(*, to : String, from : String = "ada@example.org", subject : String = "Hello", text : String = "Hi") : Azu::Mailbox::InboundEmail
            Azu::CONFIG.mailbox.sources = SPEC_MAILS
            raw = "From: #{from}\r\nTo: #{to}\r\nSubject: #{subject}\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n#{text}\r\n"
            key = "spec-#{SPEC_MAILS.raw.size}"
            SPEC_MAILS.raw[key] = raw.to_slice
            Azu::Mailbox::InboundEmail.new(key, "spec", to, raw.bytesize.to_i64)
          end

          # The name of the mailbox the routes give *email* to.
          def mailbox_for(email : Azu::Mailbox::InboundEmail) : String?
            Azu::CONFIG.mailbox.router.find?(email).try(&.name)
          end

          CRYSTAL
      end
    end
  end
end
