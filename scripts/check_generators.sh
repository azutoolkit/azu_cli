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
"$AZU_BIN" generate mailer Notification welcome
"$AZU_BIN" generate mailer Synchronous welcome --skip job
# The mailer generator adds carbon itself and registers its job's queue.
grep -q "^  carbon:" shard.yml || { echo "generate mailer did not add carbon to shard.yml" >&2; exit 1; }
grep -q "register_job_type(NotificationMailerJob)" src/initializers/joobq.cr || { echo "generate mailer did not register its job" >&2; exit 1; }
shards install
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
message = NotificationMailer.new.welcome(to: Carbon::Address.new("Recipient", "recipient@example.test"), name: "Test")
raise "wrong sender" unless message.from.address == (ENV["MAILER_FROM_EMAIL"]? || "noreply@example.com")
message.deliver
raise "message not delivered" unless Carbon::DevAdapter.delivered?(message)
NotificationMailerJob.new("welcome", "second@example.test", {"name" => "Second"}).perform
raise "job not delivered" unless Carbon::DevAdapter.delivered_emails.size == 2
SynchronousMailer.preview("welcome").deliver
raise "sync mailer not delivered" unless Carbon::DevAdapter.delivered_emails.size == 3
raise "validator contract" unless AuditRecordValidator.new(Audit.new(code: "example")).valid?.empty?
component = CounterComponent.new(1, Time.utc)
component.content
raise "mailer queue not registered" unless JoobQ.config.queue_configs["notification_mailer"]?.try(&.[:job_class_name]) == "NotificationMailerJob"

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
puts "Generated messages, delivery job, validator, component and middleware passed"
CR
CRYSTAL_ENV=test crystal run verify_generators.cr --error-trace

if [ "$TYPE" = web ]; then
  crystal spec spec/components/counter_spark_spec.cr --error-trace
fi
