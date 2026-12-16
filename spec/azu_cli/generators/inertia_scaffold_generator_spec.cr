require "../../spec_helper"
require "file_utils"
require "../../support/generator_helpers"

include GeneratorHelpers

private ATTRIBUTES = {"title" => "string", "body" => "text", "published" => "bool", "rating" => "float64?", "due" => "date?", "starts_at" => "time?", "token" => "uuid"}

private def scaffold(framework : String = "react", attributes : Hash(String, String) = ATTRIBUTES, name : String = "Post") : AzuCLI::Generate::InertiaScaffold
  AzuCLI::Generate::InertiaScaffold.new(name, attributes, framework, "Blog")
end

private def in_project(package : String? = %({"devDependencies": {"@inertiajs/vue3": "3.11.0"}}), app : String = %(require "azu/inertia"\n), pages : Bool = true, &)
  dir = File.join(Dir.tempdir, "azu_inertia_scaffold_#{Process.pid}_#{Random.rand(1_000_000)}")
  FileUtils.mkdir_p(File.join(dir, "src"))
  FileUtils.mkdir_p(File.join(dir, "frontend/pages")) if pages
  File.write(File.join(dir, "package.json"), package) if package
  File.write(File.join(dir, "src/blog.cr"), app)
  yield dir
ensure
  FileUtils.rm_rf(dir) if dir
end

describe AzuCLI::Generate::InertiaScaffold do
  describe ".framework" do
    it "reads the client framework from the project's Inertia adapter" do
      in_project { |dir| AzuCLI::Generate::InertiaScaffold.framework(dir).should eq("vue") }
      in_project(%({"dependencies": {"@inertiajs/svelte": "3.11.0"}})) { |dir| AzuCLI::Generate::InertiaScaffold.framework(dir).should eq("svelte") }
    end

    it "is nil for a project that is not an Inertia one" do
      in_project(package: nil) { |dir| AzuCLI::Generate::InertiaScaffold.framework(dir).should be_nil }
      in_project(%({"devDependencies": {"vite": "8.4.4"}})) { |dir| AzuCLI::Generate::InertiaScaffold.framework(dir).should be_nil }
      in_project(app: %(require "azu"\n)) { |dir| AzuCLI::Generate::InertiaScaffold.framework(dir).should be_nil }
      in_project(pages: false) { |dir| AzuCLI::Generate::InertiaScaffold.framework(dir).should be_nil }
      in_project("not json") { |dir| AzuCLI::Generate::InertiaScaffold.framework(dir).should be_nil }
    end
  end

  it "refuses a framework, a resource name and a field name it cannot turn into code" do
    expect_raises(ArgumentError, /Unknown Inertia framework 'angular'/) { scaffold("angular") }
    expect_raises(ArgumentError, /Invalid resource name/) { scaffold(name: %(Post";alert(1)//)) }
    expect_raises(ArgumentError, /would hide a constant/) { scaffold(name: "Request") }
    expect_raises(ArgumentError, /Invalid field name/) { scaffold(attributes: {"ti`tle" => "string"}) }
  end

  it "writes the reading endpoints and typed props, and leaves the writes to the web scaffold" do
    files = scaffold.files
    AzuCLI::Generate::InertiaScaffold::READS.each do |action|
      files.has_key?("src/endpoints/posts/#{action}_endpoint.cr").should be_true
      files.has_key?("src/pages/posts/#{action}_props.cr").should be_true
    end
    AzuCLI::Generate::InertiaScaffold::WRITES.each { |action| files.has_key?("src/endpoints/posts/#{action}_endpoint.cr").should be_false }

    index = files["src/endpoints/posts/index_endpoint.cr"]
    index.should contain("include Azu::Endpoint(Posts::IndexRequest, Azu::Inertia::Response(Posts::IndexProps))")
    index.should contain(%(get "/posts"))
    index.should contain(%(Azu::Inertia.render "Posts/Index", Posts::IndexProps.new(Post.all.to_a)))

    edit = files["src/endpoints/posts/edit_endpoint.cr"]
    edit.should contain(%(get "/posts/:id/edit"))
    edit.should contain("Post.find?(edit_request.id) || raise Azu::Response::NotFound.new(context.request.path)")

    record = files["src/pages/posts/record_props.cr"]
    record.should contain("struct Posts::RecordProps")
    record.should contain(%(require "uuid/json"))
    record.should contain("getter rating : Float64?")
    record.should contain("@due = record.due")
    files["src/pages/posts/index_props.cr"].should contain("getter records : Array(Posts::RecordProps)")
    files["src/pages/posts/show_props.cr"].should contain("getter record : Posts::RecordProps")
    scaffold(attributes: {"title" => "string"}).files["src/pages/posts/record_props.cr"].should_not contain("uuid")
  end

  it "describes each field to the client with the control that edits it" do
    fields = scaffold.files["frontend/pages/Posts/fields.js"]
    fields.should contain(%({"name":"title","label":"Title","input":"text","required":true}))
    fields.should contain(%({"name":"body","label":"Body","input":"textarea","required":true}))
    fields.should contain(%({"name":"published","label":"Published","input":"checkbox","required":false}))
    fields.should contain(%({"name":"rating","label":"Rating","input":"number","required":false,"step":"any"}))
    fields.should contain(%({"name":"due","label":"Due","input":"date","required":false}))
    fields.should contain(%({"name":"starts_at","label":"Starts at","input":"datetime-local","required":false}))
    fields.should_not contain("%")
  end

  {"react" => "jsx", "vue" => "vue", "svelte" => "svelte"}.each do |framework, extension|
    it "writes the #{framework} pages: every route filled in, deletes naming the record, errors shown" do
      files = scaffold(framework, name: "BlogPost").files
      pages = %w(Index Show New Edit Form).map { |name| files["frontend/pages/BlogPosts/#{name}.#{extension}"] }
      pages.each { |page| page.should_not match(/%\w+%/) }
      index, _show, new_page, edit, form = pages
      index.should contain(%(href="/blog_posts/new"))
      index.should contain("New blog post")
      index.should contain("data: { id: record.id }")
      new_page.should contain(%(action="/blog_posts" method="post"))
      edit.should contain("/blog_posts/${record.id}")
      edit.should contain(%(method="patch"))
      form.should contain(%(preserveState: "errors"))
      form.should contain("errors[field.name]")
      form.should contain("payload(data)")
      files.keys.count(&.starts_with?("frontend/pages/BlogPosts/")).should eq(6)
    end
  end

  it "renders into a project and then refuses to replace what it wrote" do
    in_project do |dir|
      generator = scaffold("vue")
      generator.conflict(dir).should be_nil
      written = generator.render(dir)
      written.should eq(generator.files.keys)
      written.each { |path| File.exists?(File.join(dir, path)).should be_true }
      generator.conflict(dir).to_s.should contain("src/pages/posts/record_props.cr exists")
    end
  end

  describe "azu generate scaffold --inertia" do
    it "refuses a project that is not an Inertia one, and incompatible modes, writing nothing" do
      in_generated_project do
        [%w(scaffold Product name:string --inertia), %w(scaffold Product name:string --inertia --spark),
         %w(scaffold Product name:string --inertia --api-only), %w(model Product name:string --inertia)].each do |args|
          command = AzuCLI::Commands::Generate.new
          command.parse_args(args)
          command.execute.success?.should be_false
          File.exists?("src/models/product.cr").should be_false
        end
      end
    end

    it "writes the web scaffold's writes and the Inertia reads in an Inertia project" do
      in_generated_project do
        Dir.mkdir_p("frontend/pages")
        File.write("package.json", %({"devDependencies": {"@inertiajs/react": "3.11.0"}}))
        File.write("src/blog.cr", %(require "azu"\nrequire "azu/inertia"\n))
        command = AzuCLI::Commands::Generate.new
        command.parse_args(%w(scaffold Product name:string active:bool --inertia))
        command.execute.success?.should be_true

        File.read("src/endpoints/products/index_endpoint.cr").should contain(%(Azu::Inertia.render "Products/Index"))
        File.read("src/endpoints/products/create_endpoint.cr").should contain("status: 303")
        File.exists?("src/models/product.cr").should be_true
        File.exists?("src/requests/products/destroy_request.cr").should be_true
        File.exists?("frontend/pages/Products/Form.jsx").should be_true
        File.exists?("src/pages/products/index_page.cr").should be_false
        Dir.glob("public/templates/**/products/*.jinja").should be_empty

        again = AzuCLI::Commands::Generate.new
        again.parse_args(%w(scaffold Product name:string --inertia))
        again.execute.success?.should be_false
      end
    end
  end
end
