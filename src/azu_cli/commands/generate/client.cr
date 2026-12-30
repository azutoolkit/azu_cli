require "../generate"
require "../../typescript/client"

module AzuCLI
  module Commands
    # `azu generate client`: the app's endpoints as one TypeScript file. The app is compiled to get its OpenAPI document,
    # so unlike the other generators this one does not run in a copy of the project: the plan holds its one file.
    class Generate < Base
      CLIENT_PATH = "frontend/api/client.ts"

      private def generate_client(args : Array(String), ui : UI::Reporter, interactive : Bool) : Result
        @generator_type = "client"
        return usage_error("generate client takes no name (got #{positional[1..].join(" ")})") if positional.size > 1
        path = @options["output"]? || CLIENT_PATH
        if message = client_path_problem(path)
          return usage_error(message)
        end
        app_file = "./src/#{Utils.project_name}.cr"
        return Result.error("#{app_file} not found: run 'azu generate client' in the root of an Azu project") unless File.exists?(app_file)

        client = TypeScript::Client.new(JSON.parse(OpenAPI::Export.loader.call(app_file, Utils.project_name, "1.0.0")), Utils.project_module_name)
        return Result.error("The app has no endpoint to call: nothing was written") if client.operations.empty?
        return check_client(path, client) if @check

        present(GeneratePlan.of({path => client.to_s}, client_notes(client)), args, ui, interactive)
      rescue ex : AzuCLI::OpenAPI::Exporter::Error
        Result.error(ex.message.to_s)
      end

      # The path has to be a file of the project, and one this command wrote.
      private def client_path_problem(path : String) : String?
        return "--output must be a .ts file" unless path.ends_with?(".ts")
        return "--output must be a path inside the project" if Path[path].absolute? || Path[path].normalize.parts.first? == ".."
        return "#{path} is a symlink: remove it, or give another --output" if File.symlink?(path)
        return if @force || !File.exists?(path) || File.read(path).starts_with?(TypeScript::Client::MARKER)
        "#{path} was not written by 'azu generate client': give another --output, or --force to overwrite it"
      end

      private def check_client(path : String, client : TypeScript::Client) : Result
        current = File.exists?(path) && File.read(path) == client.to_s
        stdout.puts({file: path, up_to_date: current, notes: client_notes(client)}.to_json) if json?
        return Result.error("#{path} is out of date: run 'azu generate client'") unless current
        stdout.puts "#{path} is up to date" unless json?
        success
      end

      private def client_notes(client : TypeScript::Client) : Array(String)
        untyped = client.untyped
        return [] of String if untyped.empty?
        ["#{untyped.size} of #{client.operations.size} methods return unknown, because the document does not describe the response " \
         "(it is not JSON::Serializable): #{untyped.join(", ") { |operation| "#{operation.label} (#{operation.method} #{operation.path})" }}"]
      end
    end
  end
end
