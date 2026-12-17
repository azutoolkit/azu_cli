#!/bin/sh
# Compile every public generator together and execute paths Crystal lazily checks.
# Each run owns a temporary SQLite project; no external database is mutated.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
AZU_BIN=${AZU_BIN:-$ROOT/bin/azu}
TYPE=${1:-web}
WORK=$(mktemp -d)
trap 'if [ "${KEEP_TMP:-0}" = 1 ]; then echo "kept $WORK"; else rm -rf "$WORK"; fi' EXIT
cd "$WORK"
"$AZU_BIN" new generator_matrix --yes --author Test --email test@example.com --type "$TYPE" --db sqlite --no-git --no-docker --ci None
cd generator_matrix
# A pristine project must compile before generators populate optional directories.
crystal build src/server.cr --no-codegen --error-trace
# CHECK_AZU_BRANCH pins the project's azu to a branch, to check generators against an azu that is not released yet.
if [ -n "${CHECK_AZU_BRANCH:-}" ]; then
  awk -v ref="$CHECK_AZU_BRANCH" '/^    github: azutoolkit\/azu$/ { print; print "    branch: " ref; skip = 1; next } skip && /^    version:/ { skip = 0; next } { skip = 0; print }' shard.yml >shard.yml.new && mv shard.yml.new shard.yml
  grep -q "branch: $CHECK_AZU_BRANCH" shard.yml || { echo "could not pin azu to $CHECK_AZU_BRANCH" >&2; exit 1; }
fi
shards install
# The azu a new project requires must have what the mailer and feature generators build on: a project as generated
# takes both. Only an azu pinned by hand (CHECK_AZU_BRANCH) may lack them, and then both must refuse.
if [ -z "${CHECK_AZU_BRANCH:-}" ]; then
  for module in mail/mail.cr features/features.cr; do
    [ -f "lib/azu/src/azu/$module" ] || { echo "the azu a new project installs has no azu/${module%/*}: raise Project::AZU_VERSION" >&2; exit 1; }
  done
fi
"$AZU_BIN" generate joobq --force
"$AZU_BIN" session:setup --force
"$AZU_BIN" generate scaffold Post title:string body:text
"$AZU_BIN" generate model Audit code:string
"$AZU_BIN" generate endpoint Post index --force
"$AZU_BIN" generate service Post title:string body:text --force
"$AZU_BIN" generate request Post create title:string body:text --force
"$AZU_BIN" generate response Post show title:string body:text --force
"$AZU_BIN" generate page Post index title:string body:text --force
"$AZU_BIN" generate template Post index title:string body:text --force
"$AZU_BIN" generate migration AddAuditIndex
"$AZU_BIN" generate data:migration BackfillAudit
"$AZU_BIN" generate seed Audit --env test
"$AZU_BIN" generate component Counter count:int32 today:date
"$AZU_BIN" generate validator AuditRecord --record Audit
# Every middleware type is compiled, and driven below.
"$AZU_BIN" generate middleware Trace --type logging
"$AZU_BIN" generate middleware Api --type authentication
"$AZU_BIN" generate middleware Gate --type authorization
"$AZU_BIN" generate middleware Origins --type cors
"$AZU_BIN" generate middleware Limit --type rate_limiting
"$AZU_BIN" generate middleware Plain --type custom
refused() {
  status=0
  "$AZU_BIN" generate "$@" >/dev/null 2>&1 || status=$?
  if [ "$status" != 2 ]; then
    echo "azu generate $* must be a usage error (exit code 2), was $status" >&2
    exit 1
  fi
}
refused middleware Trace --type loging
refused middleware bad_name
refused component '../Evil'
refused validator Audit --record 'User; exit'
refused mailer Notify 'Welcome-Back'
refused migration BackfillThings name:string
if [ -n "$(find src -name '*vil*' -o -name '*loging*')" ]; then
  echo "a refused generator wrote files" >&2
  exit 1
fi
# Column and index migrations, and the field types beyond string.
"$AZU_BIN" generate migration add_slug_to_posts slug:string
"$AZU_BIN" generate migration add_index_to_posts slug:string
"$AZU_BIN" generate model Event ref:uuid payload:json day:date note:text happened_at:time
"$AZU_BIN" generate channel Chat
"$AZU_BIN" generate job Cleanup id:int64
# The mailer generator builds on azu/mail. With an azu that has none it must refuse, and write nothing.
if [ -f lib/azu/src/azu/mail/mail.cr ]; then
  "$AZU_BIN" generate mailer Notification welcome password_reset
else
  if "$AZU_BIN" generate mailer Notification welcome >mailer.out 2>&1; then echo "the mailer generator accepted an azu without azu/mail" >&2; exit 1; fi
  grep -q "shards update azu" mailer.out || { echo "the mailer generator did not say how to get azu/mail" >&2; cat mailer.out >&2; exit 1; }
  [ ! -e src/mailers/notification_mailer.cr ] || { echo "the refused mailer generator wrote files" >&2; exit 1; }
fi
# The same for the feature generator and azu/features.
if [ -f lib/azu/src/azu/features/features.cr ]; then
  "$AZU_BIN" generate feature new_checkout --percentage 10
  grep -q "new_checkout" src/initializers/features.cr || { echo "the feature generator defined no flag" >&2; exit 1; }
else
  if "$AZU_BIN" generate feature new_checkout >feature.out 2>&1; then echo "the feature generator accepted an azu without azu/features" >&2; exit 1; fi
  grep -q "shards update azu" feature.out || { echo "the feature generator did not say how to get azu/features" >&2; cat feature.out >&2; exit 1; }
  [ ! -e src/initializers/features.cr ] || { echo "the refused feature generator wrote files" >&2; exit 1; }
fi
"$AZU_BIN" generate api_resource Product name:string
"$AZU_BIN" openapi:generate "$ROOT/spec/fixtures/generators/openapi.yaml"
# Auth requires its own session payload; session:setup is checked separately first.
crystal build src/server.cr --no-codegen --error-trace
if [ "$TYPE" = web ]; then
  "$AZU_BIN" generate spark Counter count:int32 ratio:float32 total:int64 score:float64 enabled:bool title:string --page
  "$AZU_BIN" generate spark:scaffold Inventory label:string price:float64 enabled:bool
  rm src/initializers/session.cr
  "$AZU_BIN" generate auth
else
  if "$AZU_BIN" generate spark Counter --page; then
    echo "Spark must reject API-only projects" >&2
    exit 1
  fi
  if "$AZU_BIN" generate auth; then
    echo "API session authentication must be rejected explicitly" >&2
    exit 1
  fi
fi
crystal build src/server.cr --no-codegen --error-trace
crystal build src/worker.cr --no-codegen --error-trace
cat > verify_generators.cr <<'CR'
require "./src/generator_matrix"
require "./src/db/migrations/**"
require "./src/db/data_migrations/**"
require "./src/db/seeds/test/**"
invoice = Invoice.new(name: "Example", display_name: "Visible")
raise "OpenAPI JSON field names" unless JSON.parse(invoice.to_json)["displayName"].as_s == "Visible"
contract = Invoices::InvoicesCreateRequest.from_json(%({"name":"Example","displayName":"Visible"}))
raise "OpenAPI request field names" unless contract.display_name == "Visible"
raise "OpenAPI route parameters" unless File.read("src/endpoints/invoices/invoices_show_endpoint.cr").includes?(%(get "/invoices/:id"))
begin
  Invoices::InvoicesShowEndpoint.new.call
  raise "OpenAPI endpoint must require an application implementation"
rescue ex : Azu::Response::Error
  raise "OpenAPI stub status" unless ex.status_code == 501
end
raise "OpenAPI object response" unless Invoices::InvoicesShowPage.new(name: "Example").render_json.includes?("Example")
raise "OpenAPI created response" unless Invoices::InvoicesCreatePage.new(name: "Created").render_json.includes?("Created")
raise "OpenAPI array response" unless JSON.parse(Invoices::InvoicesIndexPage.new([invoice]).render_json).as_a.size == 1
{% if @top_level.has_constant?("NotificationMailer") %}
  Azu::Mail.clear_deliveries
  message = NotificationMailer.new.password_reset("recipient@example.test")
  raise "wrong subject" unless message.subject == "Password reset"
  raise "no html body" unless message.html.to_s.includes?("recipient@example.test")
  raise "no text body" unless message.text.to_s.starts_with?("Password reset")
  message.from = Azu::Mail::Address.parse("App <noreply@example.test>")
  message.deliver
  raise "message not delivered" unless Azu::Mail.deliveries.size == 1
{% end %}
raise "validator contract" unless AuditRecordValidator.new(Audit.new(code: "example")).valid?.empty?
component = CounterComponent.new(1, Time.utc)
component.content

# Every middleware type, mounted in one chain and driven on its own.
chain = [TraceMiddleware.new, OriginsMiddleware.new(["https://app.example"]), LimitMiddleware.new,
         ApiMiddleware.new("check-generators-token"), GateMiddleware.new, PlainMiddleware.new] of HTTP::Handler
HTTP::Server.build_middleware(chain)

def answer(handler : HTTP::Handler, path : String, headers = HTTP::Headers.new, method = "GET")
  io = IO::Memory.new
  response = HTTP::Server::Response.new(io)
  handler.next = ->(context : HTTP::Server::Context) { context.response.print "next"; nil }
  handler.call(HTTP::Server::Context.new(HTTP::Request.new(method, path, headers), response))
  response.close
  {response.status_code, response.headers}
end

api = ApiMiddleware.new("check-generators-token")
raise "authentication lets a request without a token through" unless answer(api, "/posts")[0] == 401
raise "authentication lets a wrong token through" unless answer(api, "/posts", HTTP::Headers{"Authorization" => "Bearer wrong"})[0] == 401
raise "authentication refuses the right token" unless answer(api, "/posts", HTTP::Headers{"Authorization" => "Bearer check-generators-token"})[0] == 200
raise "authentication guards /health" unless answer(api, "/health")[0] == 200
raise "a public path covers names that only start like it" unless answer(api, "/healthy")[0] == 401
raise "authorization allows before a rule is written" unless answer(GateMiddleware.new, "/posts")[0] == 403
origins = OriginsMiddleware.new(["https://app.example"])
raise "cors refuses its origin" unless answer(origins, "/", HTTP::Headers{"Origin" => "https://app.example"})[1]["Access-Control-Allow-Origin"]? == "https://app.example"
raise "cors allows another origin" if answer(origins, "/", HTTP::Headers{"Origin" => "https://evil.example"})[1].has_key?("Access-Control-Allow-Origin")
preflight = answer(origins, "/", HTTP::Headers{"Origin" => "https://app.example", "Access-Control-Request-Method" => "POST"}, "OPTIONS")
raise "cors preflight" unless preflight[0] == 204 && preflight[1].has_key?("Access-Control-Allow-Methods")
limit = LimitMiddleware.new
codes = (1..(LimitMiddleware::LIMIT + 1)).map { answer(limit, "/posts")[0] }
raise "rate limiting" unless codes.count(200) == LimitMiddleware::LIMIT && codes.last == 429
raise "logging and custom pass the request on" unless answer(TraceMiddleware.new, "/posts")[0] == 200 && answer(PlainMiddleware.new, "/posts")[0] == 200
puts "Generated messages, validator, component and middleware passed"
CR
CRYSTAL_ENV=test crystal run verify_generators.cr --error-trace

if [ "$TYPE" = web ]; then
  crystal spec spec/components/counter_spark_spec.cr --error-trace
fi
