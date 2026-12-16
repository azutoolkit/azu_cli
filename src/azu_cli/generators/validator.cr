require "teeplate"

module AzuCLI
  module Generate
    # Validator generator that creates Azu::Validator classes
    class Validator < Teeplate::FileTree
      directory "#{__DIR__}/../templates/scaffold/src/validators"
      OUTPUT_DIR = "./src/validators"

      property name : String
      property record_type : String
      property snake_case_name : String

      def initialize(@name : String, @record_type : String = "User")
        @snake_case_name = @name.underscore
      end

      # Convert name to validator class name
      def class_name : String
        @name.camelcase + "Validator"
      end
    end
  end
end
