require "teeplate"

module AzuCLI
  module Generate
    # Mailer generator for email functionality using Carbon
    # Carbon: https://github.com/luckyframework/carbon
    class Mailer < Teeplate::FileTree
      directory "#{__DIR__}/../templates/mailer"
      OUTPUT_DIR = "."

      property name : String
      property methods : Array(String)
      property snake_case_name : String
      property camel_case_name : String
      property async : Bool

      def initialize(@name : String, @methods : Array(String) = [] of String, @async : Bool = true)
        # "UserMailer" and "User" both give UserMailer, not UserMailerMailer.
        base = @name.rchop("Mailer").presence || @name
        @snake_case_name = base.underscore
        @camel_case_name = base.camelcase
        @methods = ["welcome"] if @methods.empty?
      end

      # "password_reset" is mailed as "Password Reset".
      def subject_for(method_name : String) : String
        method_name.split("_").map(&.capitalize).join(" ")
      end

      # Teeplate renders these (it never calls a `filter`). Without async delivery (`--skip job`) nothing
      # enqueues the mailer job, so its file is not written.
      def rendered_file_entries
        file_entries.reject { |entry| !@async && entry.path.to_s.starts_with?("src/jobs/") }
      end

      # Check if async delivery is enabled
      def async_enabled? : Bool
        @async
      end

      # Get template names for generation
      def template_names : Array(String)
        @methods
      end

      CARBON_VERSION    = "~> 0.6.1"
      JOOBQ_INITIALIZER = "src/initializers/joobq.cr"

      def job_class_name : String
        "#{@camel_case_name}MailerJob"
      end

      # A JoobQ queue runs one job class, so every mailer has a queue of its own.
      def queue_name : String
        "#{@snake_case_name}_mailer"
      end

      # The lines that make a worker run the mailer's queue.
      def queue_registration : String
        <<-CRYSTAL

          # #{@camel_case_name}Mailer delivers `*_later` mail through this queue.
          JoobQ::QueueFactory.register_job_type(#{job_class_name})
          JoobQ.config.queue_configs[#{queue_name.inspect}] = {job_class_name: #{job_class_name.inspect}, workers: 1, throttle: nil}

          CRYSTAL
      end

      # Registers the job and its queue in the JoobQ initializer, once. False when there is no initializer.
      def register_queue(initializer : String = JOOBQ_INITIALIZER) : Bool
        return false unless File.exists?(initializer)

        text = File.read(initializer)
        return true if text.includes?("register_job_type(#{job_class_name})")

        File.write(initializer, text.rstrip + "\n" + queue_registration)
        true
      end
    end
  end
end
