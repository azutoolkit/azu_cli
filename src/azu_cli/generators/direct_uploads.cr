require "./app_wiring"

module AzuCLI
  module Generate
    # The endpoint of `scaffold --direct-uploads`: it lets a browser send a file to the storage service itself, before the
    # form is sent. One for the whole app, written once.
    class DirectUploads < AppFiles
      PATH           = "src/endpoints/direct_uploads/create_endpoint.cr"
      AUTHENTICATION = "src/middleware/authentication.cr"
      # What azu 1.36.0 added: the call, and the script for the form.
      NEEDS = %w[lib/azu/src/azu/storage/cql/direct_upload.cr lib/azu/src/azu/storage/client/azu_storage.js]

      def self.available?(root : String = ".") : Bool
        NEEDS.all? { |path| File.exists?(File.join(root, path)) }
      end

      # *signed_in*: the project has `azu generate auth`, so only its users may upload.
      def initialize(app_module : String, @signed_in : Bool = File.exists?(AUTHENTICATION))
        super(app_module)
      end

      # Nothing when the app has the endpoint: its rules are the app's own by now.
      def files : Hash(String, String)
        File.exists?(PATH) ? {} of String => String : {PATH => source}
      end

      # What the person has to know about who may upload.
      def note : String?
        return if @signed_in || File.exists?(PATH)
        "#{PATH} is open: anyone can upload files. Say in it who may, or run azu generate auth first"
      end

      protected def wire(wiring : AppWiring) : Nil
      end

      private def source : String
        String.build do |io|
          io << "module " << app_module << "\n"
          io << "  # Where a browser asks to send one file to the storage service itself (azu's docs/how-to/file-handling/upload-directly.md).\n"
          io << "  # Each request writes a row: limit how many one person may send with Azu::Handler::Throttle.\n"
          io << "  # Anyone may upload: say here who may, before the app is public.\n" unless @signed_in
          io << "  struct DirectUploads::CreateEndpoint\n"
          io << "    include Azu::Endpoint(Azu::Storage::DirectUploadRequest, Azu::Storage::DirectUploadResponse)\n"
          io << "    include Authentication\n" if @signed_in
          io << "\n    MAX_SIZE = 20 * 1024 * 1024\n"
          io << "\n    post \"/direct_uploads\"\n    success_status 201\n"
          io << "\n    def call : Azu::Storage::DirectUploadResponse\n"
          io << "      raise Azu::Response::AuthenticationError.new(\"Sign in to upload files\") unless current_user\n" if @signed_in
          io << "      status 201\n"
          io << "      # The type is what the browser says: `content_types: [\"image/*\"]` refuses the others.\n"
          io << "      Azu::Storage.direct_upload!(direct_upload_request, max_size: MAX_SIZE)\n"
          io << "    end\n  end\nend\n"
        end
      end
    end
  end
end
