require "teeplate"

module AzuCLI
  module Generate
    # Job generator that creates JoobQ::Job structs
    # Generates background job classes with modern JoobQ API support
    class Job < Teeplate::FileTree
      directory "#{__DIR__}/../templates/scaffold/src/jobs"
      OUTPUT_DIR = "./src/jobs"

      property name : String
      property parameters : Hash(String, String)
      property queue : String
      property retries : Int32
      property expires : String
      property snake_case_name : String

      EXPIRY = /\A(\d+)\.(minute|hour|day|week)s?\z|\A1\.month\z/

      IDENTIFIER = /\A[A-Za-z][A-Za-z0-9_]*\z/
      FIELD_NAME = /\A[a-z_][a-z0-9_]*\z/
      QUEUE_NAME = /\A[A-Za-z0-9_.:\-]+\z/

      TYPES = %w[string text int32 integer int64 float32 float64 float bool boolean time datetime date array hash json uuid]
      # What `JoobQ::Job` keeps in every job: a parameter of that name would replace it (`queue`, `retries`) or not compile.
      RESERVED = %w[jid queue retries max_retries expires status format_version error enqueue_time]

      # Why this job cannot be generated, if it cannot: everything here ends up as Crystal source
      def self.error_for(name : String, parameters : Hash(String, String), queue : String = "default", expires : String = "1.days") : String?
        return "Invalid job name '#{name}'. Use letters, digits and underscores, starting with a letter." unless name.matches?(IDENTIFIER)
        parameters.each do |parameter, type|
          return "Invalid parameter name '#{parameter}'. Use lowercase letters, digits and underscores, not starting with a digit." unless parameter.matches?(FIELD_NAME)
          return "Parameter '#{parameter}' is a field every JoobQ job has; choose another name." if RESERVED.includes?(parameter)
          return "Invalid type '#{type}' for parameter '#{parameter}'. Supported types: #{TYPES.join(", ")}." unless TYPES.includes?(type.chomp('?').downcase)
        end
        return "Invalid queue name '#{queue}'." unless queue.matches?(QUEUE_NAME)
        "Unsupported expiry '#{expires}'. Use a form such as 30.minutes, 1.hour, 2.days or 1.week." unless EXPIRY.matches?(expires.downcase)
      end

      def initialize(@name : String, @parameters : Hash(String, String) = {} of String => String, @queue : String = "default", @retries : Int32 = 3, @expires : String = "1.days")
        if message = Job.error_for(@name, @parameters, @queue, @expires)
          raise ArgumentError.new(message)
        end
        @snake_case_name = file_base_name(@name)
      end

      # The file name stem: "EmailJob" and "Email" both give "email", the template adds the "_job" suffix
      private def file_base_name(name : String) : String
        stem = name.underscore.sub(/_job\z/, "")
        stem.empty? ? name.underscore : stem
      end

      # Convert name to job struct name
      def job_struct_name : String
        # Ensure Job suffix is added if not present
        name_str = @name.camelcase
        name_str.ends_with?("Job") ? name_str : name_str + "Job"
      end

      # Get constructor parameters
      def constructor_params : String
        @parameters.map { |name, type| "@#{name} : #{crystal_type(type)}" }.join(", ")
      end

      # `property name : Type` lines (a type such as Hash(String, String) contains a comma, so these are
      # built from the parameters rather than split out of #constructor_params)
      def property_declarations : Array(String)
        @parameters.map { |name, type| "property #{name} : #{crystal_type(type)}" }
      end

      # `name: value` pairs for the enqueue/schedule examples in the file header
      def example_arguments : String
        @parameters.keys.map { |name| "#{name}: value" }.join(", ")
      end

      # Get Crystal type for parameter; a trailing "?" makes it nilable
      def crystal_type(param_type : String) : String
        return crystal_type(param_type.rchop('?')) + "?" if param_type.ends_with?('?')

        case param_type.downcase
        when "string", "text"
          "String"
        when "int32", "integer"
          "Int32"
        when "int64"
          "Int64"
        when "float32"
          "Float32"
        when "float64", "float"
          "Float64"
        when "bool", "boolean"
          "Bool"
        when "time", "datetime"
          "Time"
        when "date"
          "Time"
        when "array"
          "Array(String)"
        when "hash"
          "Hash(String, String)"
        when "json"
          "JSON::Any"
        when "uuid"
          "UUID"
        else
          raise ArgumentError.new("Unsupported type '#{param_type}'")
        end
      end

      # The `@expires` value: JoobQ stores when a job expires as a Unix time in milliseconds
      def expiration_time : String
        "#{expiration_span}.from_now.to_unix_ms"
      end

      private def expiration_span : String
        case @expires.downcase
        when "1.hour", "1.hours"                   then "1.hour"
        when "1.day", "1.days"                     then "1.days"
        when "7.days", "1.week"                    then "7.days"
        when "30.days", "1.month"                  then "30.days"
        when /\A(\d+)\.(minute|hour|day|week)s?\z/ then "#{$1}.#{$2}s"
        else
          raise ArgumentError.new("Unsupported expiry '#{@expires}'")
        end
      end

      # The generated file, relative to the project
      def file_path : String
        "#{OUTPUT_DIR.sub(/\A\.\//, "")}/#{@snake_case_name}_job.cr"
      end

      # Check if job has parameters
      def has_parameters? : Bool
        !@parameters.empty?
      end
    end
  end
end
