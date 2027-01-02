# The app scripts/check_remote_dashboard.py looks at. It runs with CRYSTAL_ENV=production.
require "azu"
require "azu/dev/remote"

module Ledger
  include Azu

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
    config.on_audit do |event|
      next unless action = event.action
      line = {action: action, person: event.principal.try(&.id), code: event.error_code, details: event.details}.to_json
      File.open(ENV["AUDIT"], "a", &.puts(line))
    end
  end
end

Ledger.start
