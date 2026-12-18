# JoobQ reads REDIS_URL (including its database and TLS) or REDIS_HOST/PORT/PASS.
require "joobq"
# Every job in src/jobs (`azu generate job SendEmail to:string` creates one there)
require "../jobs/**"

JoobQ.configure do |config|
  # Queue settings
  config.default_queue = "default"
  config.retries = 3
  config.expires = 1.day

  # Opt in with `azu jobs:worker --api` and management tokens.
  config.rest_api_enabled = false

  # Enable statistics tracking
  config.stats_enabled = true
end

# The queues a worker (src/worker.cr, `azu jobs:worker`) runs: register the job class, then name its queue and
# its number of workers. JoobQ.forge starts the queues listed in queue_configs.
# JoobQ::QueueFactory.register_job_type(SendEmailJob)
# JoobQ.config.queue_configs["default"] = {job_class_name: "SendEmailJob", workers: 2, throttle: nil}

# Disable REST API for worker processes
if ARGV.includes?("--worker")
  JoobQ.config.rest_api_enabled = false
  Log.info { "JoobQ REST API disabled for worker process" }
end
