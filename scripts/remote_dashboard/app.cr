# The app scripts/check_remote_dashboard.py looks at. It runs with CRYSTAL_ENV=production.
require "azu"
require "azu/dev/remote"
require "azu/features"

module Ledger
  include Azu

  # As Redis would be: one place for every process.
  class Switches < Azu::Features::Store
    @kept = {} of String => Azu::Features::State

    def get(name : String) : Azu::Features::State?
      @kept[name]?
    end

    def put(name : String, state : Azu::Features::State) : Nil
      @kept[name] = state
    end

    def delete(name : String) : Nil
      @kept.delete(name)
    end
  end

  task "users:unlock", "Lets somebody sign in again", args: ["email"], remote: true do |task|
    task.puts "unlocked #{task["email"]}"
  end

  task "users:delete", "Not for here", args: ["email"] do |task|
    task.puts "deleted"
  end

  struct Page
    include Azu::Response

    def render
      "hello"
    end
  end

  struct Nothing
    include Azu::Request
  end

  struct Hello
    include Azu::Endpoint(Nothing, Page)
    get "/hello"

    def call : Page
      Page.new
    end
  end

  struct Boom
    include Azu::Endpoint(Nothing, Page)
    get "/boom/:id"

    def call : Page
      raise "Order #{params["id"]} <script>document.title='injected'</script>"
    end
  end

  configure do |config|
    # without them the people come from REMOTE_DASHBOARD_PEOPLE
    if ENV["ANA"]?
      config.remote_dashboard.signed do |people|
        people.asker "ana", File.read(ENV["ANA"])
        people.approver "sam", File.read(ENV["SAM"])
      end
    end
    config.features.store = Switches.new
    config.on_audit do |event|
      next unless action = event.action
      line = {action: action, person: event.principal.try(&.id), code: event.error_code, details: event.details}.to_json
      File.open(ENV["AUDIT"], "a", &.puts(line))
    end
  end
end

Azu::Features.define "new_checkout", description: "The new checkout"

Ledger.start
