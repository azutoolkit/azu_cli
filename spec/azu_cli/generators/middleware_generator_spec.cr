require "../../spec_helper"

private def rendered(name : String, type : String, paths = [] of String) : String
  generator = AzuCLI::Generate::Middleware.new(name, type, paths)
  dir = File.join(Dir.tempdir, "middleware_generator_#{Random::Secure.hex(8)}")
  Dir.mkdir_p(dir)
  begin
    generator.render(dir, interactive: false, list: false, color: false)
    File.read(File.join(dir, generator.file_name))
  ensure
    FileUtils.rm_rf(dir)
  end
end

describe AzuCLI::Generate::Middleware do
  describe ".problem" do
    it "accepts a CamelCase name and a known type" do
      AzuCLI::Generate::Middleware::TYPES.each do |type|
        AzuCLI::Generate::Middleware.problem("RateLimit", type).should be_nil
      end
    end

    it "refuses a name that is not a class name" do
      ["rate_limit", "Rate-Limit", "Rate Limit", "Foo; system(\"x\")", "../Evil", "", "9Lives"].each do |name|
        AzuCLI::Generate::Middleware.problem(name, "logging").to_s.should contain("not a CamelCase name")
      end
    end

    it "refuses an unknown type and names the types" do
      message = AzuCLI::Generate::Middleware.problem("Trace", "loging").to_s
      message.should contain("Unknown middleware type 'loging'")
      message.should contain("rate_limiting")
    end

    it "refuses a path that would break out of the string literal" do
      AzuCLI::Generate::Middleware.problem("Trace", "logging", ["/ok", "/a\"]; exit"]).to_s.should contain("is not a path")
      AzuCLI::Generate::Middleware.problem("Trace", "logging", ["relative"]).to_s.should contain("is not a path")
    end

    it "is what the constructor raises" do
      expect_raises(ArgumentError, /Unknown middleware type/) { AzuCLI::Generate::Middleware.new("Trace", "nope") }
    end
  end

  describe "names" do
    it "does not double the Middleware suffix" do
      generator = AzuCLI::Generate::Middleware.new("AuthMiddleware", "custom")
      generator.class_name.should eq("AuthMiddleware")
      generator.file_name.should eq("auth_middleware.cr")
    end

    it "derives the file and the environment names from the name" do
      generator = AzuCLI::Generate::Middleware.new("ApiAccess")
      generator.class_name.should eq("ApiAccessMiddleware")
      generator.file_name.should eq("api_access_middleware.cr")
      generator.token_variable.should eq("API_ACCESS_TOKEN")
      generator.origins_variable.should eq("API_ACCESS_ORIGINS")
    end
  end

  describe "public paths" do
    it "never makes every path public by default" do
      AzuCLI::Generate::Middleware::TYPES.each do |type|
        AzuCLI::Generate::Middleware.new("Sample", type).public_paths.should_not contain("/")
      end
    end

    it "uses the given paths instead of the defaults" do
      content = rendered("Gate", "authorization", ["/api/public", "/docs"])
      content.should contain(%(PUBLIC_PATHS = ["/api/public", "/docs"]))
      content.should_not contain("/health")
    end

    it "matches whole segments, not prefixes of a name" do
      rendered("Gate", "authorization").should contain(%(path == public || path.starts_with?(public.rchop("/") + "/")))
    end
  end

  describe "rendering" do
    it "writes a handler class for every type" do
      AzuCLI::Generate::Middleware::TYPES.each do |type|
        content = rendered("Sample", type)
        content.should contain("class SampleMiddleware\n  include HTTP::Handler")
        content.should contain("def call(context : HTTP::Server::Context)")
        content.should contain("call_next(context)")
        content.should end_with("end\n")
        content.should_not contain("<%")
      end
    end

    it "emits nothing azu does not have, and no stand-in security" do
      AzuCLI::Generate::Middleware::TYPES.each do |type|
        content = rendered("Sample", type)
        content.should_not contain("context.set")
        content.should_not contain("context.get?")
        content.should_not contain("User")
        content.should_not contain("token.size")
        content.should_not contain("query_params")
        content.should_not contain(%("*"]))
        content.should_not match(/Allow-Origin"\] = "\*"/)
      end
    end

    it "authentication compares a bearer token from the environment in constant time" do
      content = rendered("Api", "authentication")
      content.should contain(%(Azu::Env.secret("API_TOKEN")))
      content.should contain("Crypto::Subtle.constant_time_compare")
      content.should contain("HTTP::Status::UNAUTHORIZED")
    end

    it "authorization denies until the rule is written" do
      content = rendered("Gate", "authorization")
      content.should match(/def allowed\?\(request : HTTP::Request\) : Bool\n    false\n/)
      content.should contain("HTTP::Status::FORBIDDEN")
    end

    it "cors allows only the configured origins and echoes the one that asked" do
      content = rendered("Cors", "cors")
      content.should contain(%(ENV.fetch("CORS_ORIGINS", "")))
      content.should contain(%(response.headers["Access-Control-Allow-Origin"] = origin))
      content.should contain(%(response.headers.add("Vary", "Origin")))
    end

    it "rate limiting counts per client under a lock and forgets old windows" do
      content = rendered("RateLimit", "rate_limiting")
      content.should contain("@mutex.synchronize")
      content.should contain("@counts.clear")
      content.should contain("HTTP::Status::TOO_MANY_REQUESTS")
      content.should contain("Retry-After")
    end

    it "logging writes its line even when the chain raises" do
      content = rendered("Trace", "logging")
      content.should match(/begin\n      call_next\(context\)\n    ensure/)
    end
  end
end
