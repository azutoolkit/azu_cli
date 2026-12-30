require "../../spec_helper"
require "../../support/command_helpers"

include CommandHelpers

private AZU     = {AzuCLI::Storage::MODULE => ""}
private STORAGE = AZU.merge({"src/initializers/storage.cr" => %(require "azu/storage/cql"\n), "src/blog.cr" => "", "src/db/schema.cr" => "BlogDB = Azu::CQL.schema :blog_db do\nend\n"})

private DIRECT = STORAGE.merge(AzuCLI::Generate::DirectUploads::NEEDS.to_h { |path| {path, ""} })

private def generate(args : Array(String)) : AzuCLI::Commands::Result
  run_command(AzuCLI::Commands::Generate.new, args)[0]
end

private def written : String
  Dir.glob("{src,public}/**/*").select { |path| File.file?(path) }.join { |path| File.read(path) }
end

describe "attachment fields" do
  it "makes a web scaffold that uploads, shows and replaces files" do
    in_tmp_project(files: STORAGE) do
      generate(["scaffold", "Post", "title:string", "cover:attachment", "photos:attachments", "--web-only"]).exit_code.should eq 0
      model = File.read("src/models/post.cr")
      model.should contain "include Azu::Storage::Attachments\n  has_one_attached :cover\n  has_many_attached :photos\n"
      model.should_not contain "property cover"
      Dir.glob("src/db/migrations/*").join { |path| File.read(path) }.should_not contain "cover"
      form = File.read("public/templates/blog/posts/_form.jinja")
      form.should contain %(enctype="multipart/form-data")
      form.should contain %(<input class="file-input w-full" type="file" name="cover">)
      # azu reads `_method` from a form without files or the address, not from a multipart body
      form.should_not contain %(name="_method")
      form.should contain "?_method={{ form_method }}"
      form.index!("csrf_tag").should be < form.index!(%(type="file"))
      %w[create update].each do |action|
        File.read("src/services/posts/#{action}_service.cr").should contain "Post.transaction do\n        record.save!\n        attach(record, files)"
        File.read("src/endpoints/posts/#{action}_endpoint.cr").should contain "ensure\n      # The uploads are temporary files.\n      params.files.each_value(&.cleanup)"
      end
      File.read("public/templates/blog/posts/show_page.jinja").should contain "for file in files.photos"
      formatted = IO::Memory.new
      Process.run("crystal", ["tool", "format", "--check", "src/models", "src/services", "src/endpoints", "src/pages"], output: formatted, error: formatted)
      formatted.to_s.should eq ""
    end
  end

  it "makes an API answer each file with its path, and loads the files of a list at once" do
    in_tmp_project(files: STORAGE) do
      generate(["scaffold", "Post", "title:string", "cover:attachment", "photos:attachments", "--api-only"]).exit_code.should eq 0
      show = File.read("src/responses/posts/show_response.cr")
      show.should contain "getter cover : StoredFile?"
      show.should contain "getter photos : Array(StoredFile)"
      File.read("src/responses/posts/index_response.cr").should contain "Post.preload_attachments(records)"
    end
  end

  it "sends the files of a form directly with --direct-uploads, and still takes them without JavaScript" do
    in_tmp_project(files: DIRECT) do
      result = generate(["scaffold", "Post", "title:string", "cover:attachment", "photos:attachments", "--direct-uploads"])
      result.exit_code.should eq 0
      form = File.read("public/templates/blog/posts/_form.jinja")
      form.should contain %(<input class="file-input w-full" type="file" name="cover" data-direct-upload="/direct_uploads">)
      form.should contain %(<script src="/files/azu_storage.js" defer></script>)
      %w[create update].each do |action|
        File.read("src/endpoints/posts/#{action}_endpoint.cr").should contain %(params.files, {"cover" => params["cover"]?, "photos" => params["photos"]?}\))
        service = File.read("src/services/posts/#{action}_service.cr")
        service.should contain "attach(record, files, signed_ids)"
        service.should contain %(when "photos" then record.photos.attach(signed_id))
        service.should contain "rescue Azu::Storage::NotFound"
      end
      endpoint = File.read("src/endpoints/direct_uploads/create_endpoint.cr")
      endpoint.should contain "Anyone may upload"
      endpoint.should contain "max_size: MAX_SIZE"
      formatted = IO::Memory.new
      Process.run("crystal", ["tool", "format", "--check", "src/services", "src/endpoints"], output: formatted, error: formatted)
      formatted.to_s.should eq ""

      # The endpoint is the app's from then on
      File.write("src/endpoints/direct_uploads/create_endpoint.cr", "# mine\n")
      generate(["scaffold", "Album", "cover:attachment", "--direct-uploads"]).exit_code.should eq 0
      File.read("src/endpoints/direct_uploads/create_endpoint.cr").should eq "# mine\n"
    end
  end

  it "lets only signed-in users upload in an app with authentication" do
    in_tmp_project(files: DIRECT.merge({"src/middleware/authentication.cr" => ""})) do
      generate(["scaffold", "Post", "cover:attachment", "--direct-uploads"]).exit_code.should eq 0
      endpoint = File.read("src/endpoints/direct_uploads/create_endpoint.cr")
      endpoint.should contain "include Authentication\n"
      endpoint.should contain "unless current_user"
      endpoint.should_not contain "Anyone may upload"
    end
  end

  it "leaves a scaffold without them as it was" do
    in_tmp_project(files: STORAGE) do
      generate(["scaffold", "Post", "title:string", "--web-only"]).exit_code.should eq 0
      written.should_not contain "multipart/form-data"
      written.should_not contain "params.files"
      written.should contain %(name="_method")
    end
  end

  it "refuses what cannot work, and writes nothing" do
    {
      {DIRECT, ["scaffold", "Post", "title:string", "--direct-uploads"], "needs an attachment field"},
      {DIRECT, ["scaffold", "Post", "cover:attachment", "--direct-uploads", "--api-only"], "an API has none"},
      {DIRECT, ["model", "Post", "cover:attachment", "--direct-uploads"], "supported by scaffold"},
      {STORAGE, ["scaffold", "Post", "cover:attachment", "--direct-uploads"], "azu 1.36.0"},
      {STORAGE, ["migration", "add_cover_to_posts", "cover:attachment"], "has_one_attached :cover"},
      {STORAGE, ["model", "Post", "cover:attachment?"], "takes no `?`"},
      {STORAGE, ["model", "Post", "cover:attachment:unique"], "no modifier"},
      {STORAGE, ["scaffold", "Post", "cover:attachment", "--spark"], "without --spark or --inertia"},
      {STORAGE, ["scaffold", "Post", "cover:attachment", "--inertia"], "without --spark or --inertia"},
      {STORAGE.reject("src/initializers/storage.cr"), ["model", "Post", "cover:attachment"], "azu storage:install"},
      {STORAGE.reject(AzuCLI::Storage::MODULE), ["model", "Post", "cover:attachment"], "azu/storage/cql"},
    }.each do |files, args, message|
      in_tmp_project(files: files) do
        result = generate(args)
        result.exit_code.should eq 2
        result.error.to_s.should contain message
        Dir.exists?("src/models").should be_false
        Dir.exists?("src/db/migrations").should be_false
      end
    end
  end
end
