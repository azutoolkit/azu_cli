require "json"
require "compiler/crystal/syntax"

module AzuCLI
  # The `verified` step of `azu verify`: types marked `@[Azu::Verified]` are held to stricter rules than the rest of
  # the code. Each rule names a way code can fail at run time that the compiler does not catch, or an outside effect
  # that a reviewer should see spelled out:
  # - `not_nil`: `not_nil!`;
  # - `cast`: `.as(`, which raises on a wrong type; `.as?` is allowed;
  # - `uninitialized`: an `uninitialized` variable;
  # - `rescue_all`: a bare `rescue`, or `rescue Exception`;
  # - `sql_text`: SQL built at run time (an interpolated string passed to `exec`, `query` and the like) instead of
  #   bound parameters;
  # - `process`: `Process.run`, `Process.new`, `Process.exec`, `system` and backticks;
  # - `sleep`: `sleep`.
  #
  # Only the parser runs (`compiler/crystal/syntax`: no types, no LLVM), so a rule sees what the code says, not what it
  # resolves to. A reopening of the type without the annotation is not checked.
  module Verified
    ANNOTATIONS = {"Verified", "Azu::Verified"}
    SQL_CALLS   = {"exec", "query", "query_one", "query_one?", "query_all", "query_each", "scalar"}
    PROCESS     = {"run", "new", "exec"}

    record Issue, file : String, line : Int32, rule : String, message : String, type : String do
      include JSON::Serializable
    end

    # What the rules find in the source files under `dirs`, and how many marked types they read.
    def self.check(dirs : Array(String) = ["src"]) : {Array(Issue), Int32}
      issues = [] of Issue
      types = 0
      dirs.flat_map { |dir| Dir.glob(File.join(dir, "**", "*.cr")) }.sort!.each do |file|
        found, count = check_source(File.read(file), file)
        issues.concat(found)
        types += count
      end
      {issues, types}
    end

    # What the rules find in `source`, and how many marked types it has. A file that does not parse is left to the
    # compile step.
    def self.check_source(source : String, file : String) : {Array(Issue), Int32}
      finder = Finder.new(file)
      Crystal::Parser.parse(source).accept(finder)
      {finder.issues, finder.types}
    rescue Crystal::SyntaxException
      {[] of Issue, 0}
    end

    # Walks a file and checks each type that an `@[Azu::Verified]` annotation comes before.
    class Finder < Crystal::Visitor
      getter issues = [] of Issue
      getter types = 0

      def initialize(@file : String)
      end

      def visit(node : Crystal::Expressions) : Bool
        marked = false
        node.expressions.each do |child|
          if child.is_a?(Crystal::Annotation)
            marked ||= ANNOTATIONS.includes?(child.path.names.join("::"))
            next
          end
          if marked && (child.is_a?(Crystal::ClassDef) || child.is_a?(Crystal::ModuleDef))
            @types += 1
            checker = Checker.new(@file, child.name.to_s)
            child.body.accept(checker)
            @issues.concat(checker.issues)
          end
          marked = false
          child.accept(self)
        end
        false
      end

      def visit(node : Crystal::ASTNode) : Bool
        true
      end
    end

    # Applies the rules to the body of one marked type.
    class Checker < Crystal::Visitor
      getter issues = [] of Issue

      def initialize(@file : String, @type : String)
      end

      def visit(node : Crystal::Call) : Bool
        receiver = node.obj
        if node.name == "not_nil!"
          add(node, "not_nil", "`not_nil!` raises on nil: handle the nil case (`if x = ...`, `||`, `try`)")
        elsif receiver.nil? && node.name == "sleep"
          add(node, "sleep", "`sleep` holds the fiber: wait with a timer step of a run, or a timeout")
        elsif (receiver.nil? && node.name == "system") || node.name == "`"
          add(node, "process", "starts a process: do it outside the verified type, where it is reviewed as an outside effect")
        elsif receiver.is_a?(Crystal::Path) && receiver.names.join("::").lchop("::") == "Process" && PROCESS.includes?(node.name)
          add(node, "process", "`Process.#{node.name}` starts a process: do it outside the verified type, where it is reviewed as an outside effect")
        elsif SQL_CALLS.includes?(node.name) && node.args.first?.is_a?(Crystal::StringInterpolation)
          add(node, "sql_text", "SQL built from an interpolated string: bind the values as parameters")
        end
        true
      end

      def visit(node : Crystal::Cast) : Bool
        add(node, "cast", "`.as(...)` raises on another type: use `.as?` or a `case ... in`")
        true
      end

      def visit(node : Crystal::UninitializedVar) : Bool
        add(node, "uninitialized", "`uninitialized` reads memory nothing wrote: give the variable a value")
        true
      end

      def visit(node : Crystal::Rescue) : Bool
        types = node.types
        if types.nil? || types.any? { |type| type.is_a?(Crystal::Path) && type.names.join("::").lchop("::") == "Exception" }
          add(node, "rescue_all", "rescues every exception: name the ones this code can handle")
        end
        true
      end

      def visit(node : Crystal::ASTNode) : Bool
        true
      end

      private def add(node : Crystal::ASTNode, rule : String, message : String) : Nil
        @issues << Issue.new(@file, node.location.try(&.line_number) || 0, rule, message, @type)
      end
    end
  end
end
