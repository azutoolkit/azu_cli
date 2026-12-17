require "../../spec_helper"
require "file_utils"

private SIGN_IN_PAGE = <<-JINJA
  <form action="/login" method="post"></form>
      <p class="text-center text-sm text-base-content/70">New here? <a href="/register">Sign up</a></p>
  JINJA

private def in_project(&)
  dir = File.join(Dir.tempdir, "azu_social_#{Process.pid}_#{Random.rand(1_000_000)}")
  Dir.mkdir_p(File.join(dir, "public/templates/blog/sessions"))
  Dir.mkdir_p(File.join(dir, "src/db/migrations"))
  File.write(File.join(dir, "shard.yml"), "name: blog\nversion: 0.1.0\n\ndependencies:\n  azu:\n    github: azutoolkit/azu\n")
  File.write(File.join(dir, ".env.example"), "CSRF_SECRET=\nSESSION_SECRET=\n")
  File.write(File.join(dir, ".env"), "CSRF_SECRET=abc\n")
  File.write(File.join(dir, "public/templates/blog/sessions/new_page.jinja"), SIGN_IN_PAGE)
  Dir.cd(dir) { yield dir }
ensure
  FileUtils.rm_rf(dir) if dir
end

private def social(providers = %w(github google)) : AzuCLI::Generate::SocialAuth
  AzuCLI::Generate::SocialAuth.new(providers, "Blog")
end

describe AzuCLI::Generate::SocialAuth do
  it "reads the provider list" do
    AzuCLI::Generate::SocialAuth.parse(" GitHub, google,,github ").should eq %w(github google)
  end

  it "refuses no provider, an unknown one, and Apple (its callback is a cross-site POST)" do
    expect_raises(ArgumentError, /at least one provider/) { social([] of String) }
    expect_raises(ArgumentError, /Unknown social provider "gitlab"/) { social(%w(github gitlab)) }
    expect_raises(ArgumentError, /Unknown social provider "apple"/) { social(%w(apple)) }
    expect_raises(ArgumentError, /Invalid module name/) { AzuCLI::Generate::SocialAuth.new(%w(github), "blog; end") }
  end

  it "registers each provider only when its id and secret are set, with the app's callback address" do
    initializer = social.files[AzuCLI::Generate::SocialAuth::SERVICE]
    initializer.should contain(%(if (id = ENV["GITHUB_CLIENT_ID"]?.presence) && (secret = ENV["GITHUB_CLIENT_SECRET"]?.presence)))
    initializer.should contain(%(Authly::Social::GitHub.new(client_id: id, client_secret: secret, redirect_uri: Blog::SocialAuth.callback_url("github"))))
    initializer.should contain("Authly::Social::Google.new(")
    initializer.should_not contain("Microsoft")
    initializer.should contain(%(config.secret_key = Azu::Env.secret("SOCIAL_AUTH_SECRET")))
    initializer.should contain("/auth/\#{provider}/callback")
  end

  it "never signs an identity in as an existing user because the email matches" do
    service = social.files["src/services/social_auth.cr"]
    service.should contain("return NO_ACCOUNT unless email && profile.email_verified? && User.find_by(email: email).nil?")
    service.should contain("Identity.find_by(provider_uid: key)")
    service.should contain("Session.session.regenerate_id")
    # a page, so the SameSite=Strict session cookie reaches /account
    service.should contain(%(<meta http-equiv="refresh" content="0;url=\#{path}">))
  end

  it "hands the flow to Authly from two GET endpoints" do
    files = social.files
    files["src/endpoints/social/start_endpoint.cr"].should contain(%(get "/auth/:provider"))
    files["src/endpoints/social/start_endpoint.cr"].should contain("Authly::SocialAuthHandler.handle_start(context, provider)")
    files["src/endpoints/social/callback_endpoint.cr"].should contain(%(get "/auth/:provider/callback"))
    files["src/endpoints/social/callback_endpoint.cr"].should contain(%(Authly::SocialAuthHandler.handle_callback(context, params["provider"])))
  end

  it "writes the files, the Identity model and migration, and wires the project" do
    in_project do |dir|
      written = social.render(dir)
      written.should contain("shard.yml")
      written.should contain(".env.example")

      File.read("shard.yml").should contain("  authly:\n    github: azutoolkit/authly\n    version: #{AzuCLI::Generate::SocialAuth::AUTHLY_VERSION}\n")
      example = File.read(".env.example")
      %w(APP_URL= SOCIAL_AUTH_SECRET= GITHUB_CLIENT_ID= GITHUB_CLIENT_SECRET= GOOGLE_CLIENT_ID= GOOGLE_CLIENT_SECRET=).each do |name|
        example.should contain(name)
      end
      env = File.read(".env")
      env.should match(/^SOCIAL_AUTH_SECRET=[0-9a-f]{64}$/m)
      env.lines.each { |line| line.should_not match(/=\s*$/) } # no empty values in .env

      page = File.read("public/templates/blog/sessions/new_page.jinja")
      page.should contain(%(<a class="btn btn-outline w-full" href="/auth/github">Continue with GitHub</a>))
      page.should contain(%(href="/auth/google">Continue with Google</a>))
      page.index("/auth/github").not_nil!.should be < page.index("New here?").not_nil!

      model = File.read("src/models/identity.cr")
      model.should contain("class Identity")
      model.should contain("property provider_uid : String")
      migration = Dir.glob("src/db/migrations/*_create_identities.cr").first
      File.read(migration).should contain("provider_uid")
    end
  end

  it "changes the project files once, and refuses to run over itself" do
    in_project do |dir|
      social.render(dir)
      AzuCLI::Generate::SocialAuth.conflict(dir).not_nil!.should contain("src/services/social_auth.cr")
      shard = File.read("shard.yml")
      env = File.read(".env")
      FileUtils.rm_rf(["src/models/identity.cr"] + Dir.glob("src/db/migrations/*"))
      social(%w(github)).render(dir)
      File.read("shard.yml").should eq shard
      File.read(".env").should eq env
      File.read("public/templates/blog/sessions/new_page.jinja").scan("/auth/github").size.should eq 1
    end
  end
end
