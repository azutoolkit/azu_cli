require "teeplate"

module AzuCLI
  module Generate
    # Component generator that creates Azu::Component classes
    class Component < Teeplate::FileTree
      directory "#{__DIR__}/../templates/scaffold/src/components"
      OUTPUT_DIR = "./src/components"

      property name : String
      property properties : Hash(String, String)
      property snake_case_name : String

      def initialize(@name : String, @properties : Hash(String, String) = {} of String => String)
        @snake_case_name = @name.underscore
      end

      # Convert name to component class name
      def class_name : String
        @name.camelcase + "Component"
      end

      # `property name : Type` lines, with a default where the type has an obvious one.
      def property_declarations : Array(String)
        @properties.map do |name, type|
          declaration = "property #{name} : #{crystal_type(type)}"
          has_default_value?(type) ? "#{declaration} = #{default_value(type)}" : declaration
        end
      end

      # Get constructor parameters
      def constructor_params : String
        params = [] of String

        @properties.each do |name, type|
          crystal_type = crystal_type(type)
          params << "@#{name} : #{crystal_type}"
        end

        params.join(", ")
      end

      # Get Crystal type for property
      def crystal_type(prop_type : String) : String
        case prop_type.downcase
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
        when "time", "datetime", "date"
          "Time"
        when "array"
          "Array(String)"
        when "hash"
          "Hash(String, String)"
        when "json"
          "JSON::Any"
        else
          "String"
        end
      end

      # Check if type has a default value
      def has_default_value?(prop_type : String) : Bool
        case prop_type.downcase
        when "array"
          true
        when "hash"
          true
        when "int32", "integer"
          true
        when "bool", "boolean"
          true
        else
          false
        end
      end

      # Get default value for property type
      def default_value(prop_type : String) : String
        case prop_type.downcase
        when "array"
          "[] of String"
        when "hash"
          "{} of String => String"
        when "int32", "integer"
          "0"
        when "bool", "boolean"
          "false"
        else
          "\"\""
        end
      end

      # Check if component has properties
      def has_properties? : Bool
        !@properties.empty?
      end
    end
  end
end
