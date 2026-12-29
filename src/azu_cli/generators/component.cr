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

      # The Crystal type of each property type
      TYPES = {
        "string" => "String", "text" => "String", "int32" => "Int32", "integer" => "Int32", "int64" => "Int64",
        "float32" => "Float32", "float64" => "Float64", "float" => "Float64", "bool" => "Bool", "boolean" => "Bool",
        "time" => "Time", "datetime" => "Time", "date" => "Time", "array" => "Array(String)",
        "hash" => "Hash(String, String)", "json" => "JSON::Any", "uuid" => "UUID",
      }

      # Get Crystal type for property; a trailing "?" makes it nilable
      def crystal_type(prop_type : String) : String
        type = TYPES[prop_type.chomp('?').downcase]? || raise ArgumentError.new(Component.type_error(prop_type))
        prop_type.ends_with?('?') ? "#{type}?" : type
      end

      # Why this component cannot be generated, if it cannot: an unknown type was written as a String, silently.
      def self.error_for(properties : Hash(String, String)) : String?
        properties.each do |name, type|
          return "#{type_error(type)} (property '#{name}')" unless TYPES.has_key?(type.chomp('?').downcase)
        end
      end

      def self.type_error(type : String) : String
        "Unsupported property type '#{type}'. Supported types: #{TYPES.keys.join(", ")}, with a trailing ? for nilable"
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
