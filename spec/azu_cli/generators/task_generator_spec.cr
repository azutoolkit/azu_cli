require "../../spec_helper"
require "../../support/generator_helpers"

include GeneratorHelpers

private MAIN = %(require "./initializers/**"\n\nmodule Blog\nend\n\nrequire "./models/**"\nrequire "./endpoints/**"\n)

private def in_app(main = MAIN, &)
  in_generated_project do
    Dir.mkdir_p("src/tasks")
    File.write("src/blog.cr", main)
    yield
  end
end

private def task(name = "users:seed", arguments = [] of String)
  AzuCLI::Generate::Task.new(name, arguments, "Blog")
end

describe AzuCLI::Generate::Task do
  it "writes the task with its arguments, a spec and once the program, and loads the tasks last" do
    in_app do
      wiring = task(arguments: ["count"]).render(".")
      source = File.read("src/tasks/users/seed.cr")
      source.should contain %(task "users:seed", "Users seed", args: ["count"] do |task|)
      source.should contain %(count = task["count"]?)
      spec = File.read("spec/tasks/users/seed_spec.cr")
      spec.should start_with %(require "../../spec_helper")
      File.read("src/blog.cr").should end_with %(require "./endpoints/**"\nrequire "./tasks/**"\n)
      program = File.read("src/tasks.cr")
      program.should contain %(require "./blog"\n\nexit Azu::AppTasks.main(ARGV)\n)
      wiring.advice.should be_empty

      File.write("src/tasks.cr", "# mine\n")
      task("clean").render(".")
      File.read("src/tasks.cr").should eq "# mine\n"
      File.read("src/blog.cr").scan("./tasks/**").size.should eq 1
      expect_raises(ArgumentError, "already exist") { task("clean").render(".") }
    end
  end

  it "does not make the app load tasks written for Topia" do
    in_app do
      File.write("src/tasks/old.cr", %(Topia.task("old")\n))
      task.render(".").advice.join.should contain "Topia"
      File.read("src/blog.cr").should eq MAIN
      File.exists?("src/tasks.cr").should be_false
    end
  end

  it "says what to add when the app file has no line it knows" do
    in_app(%(require "./initializers/**"\n)) { task.render(".").advice.join.should contain %(require "./tasks/**") }
  end

  it "refuses names that are no names" do
    ["../x", "a b", "users:", ":x", "1a", "a::b", %(a"b), "a/b", "a\n"].each { |name| expect_raises(ArgumentError, "not a task name") { task(name) } }
    ["Count", "a-b", "a:string", "\#{x}"].each { |argument| expect_raises(ArgumentError, "not an argument name") { task(arguments: [argument]) } }
    expect_raises(ArgumentError, "named twice") { task(arguments: ["a", "a"]) }
  end
end
