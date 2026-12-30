require "db"
require "mysql"
# CQL's MySQL login (`caching_sha2_password`, TLS) and nothing else of it: `require "cql/mysql"` would load the whole ORM.
require "cql/mysql/authentication"

# Another overload, as in CQL's own `cql/mysql.cr`: the driver's constructor stays as it is.
class MySql::Connection
  def initialize(options : ::DB::Connection::Options, mysql_options : CQL::MySQL::Options)
    super(options)
    @socket = CQL::MySQL::Authentication.connect(mysql_options)
  end
end

module AzuCLI
  # The CLI's own connection to a MySQL server, made as the project's is. crystal-mysql alone knows only
  # `mysql_native_password`, which a user created on MySQL 8 or later does not have; a project that requires
  # `cql/mysql` logs in with the current one. Both read the same `mysql://` URL, but differ in what they accept
  # (`cql/mysql` verifies the server's certificate unless `ssl-mode` says otherwise), so CQL's goes by a scheme of its own.
  module MySQLConnection
    SCHEME = "cql+mysql"

    class Driver < ::MySql::Driver
      class Builder < ::DB::ConnectionBuilder
        def initialize(@options : ::DB::Connection::Options, @mysql : CQL::MySQL::Options)
        end

        def build : ::DB::Connection
          ::MySql::Connection.new(@options, @mysql)
        end
      end

      def connection_builder(uri : URI) : ::DB::ConnectionBuilder
        Builder.new(connection_options(HTTP::Params.parse(uri.query || "")), CQL::MySQL::Options.from_uri(uri))
      end
    end

    ::DB.register_driver SCHEME, Driver

    # A statement of a script, whether it answers with rows (`SELECT`) or without: the driver wants to be told which.
    class ScriptStatement < ::MySql::UnpreparedStatement
      def run : Nil
        result = perform_exec_or_query([] of ::DB::Any)
        result.close if result.is_a?(::DB::ResultSet)
      end
    end

    # What the project in the current directory requires for MySQL.
    def self.project_driver : String
      uses_cql = Dir.glob("./src/initializers/**/*.cr").any? { |file| File.read(file).matches?(/^\s*require "cql\/mysql"/m) }
      uses_cql && File.exists?("./lib/cql/src/cql/mysql.cr") ? "cql/mysql" : "mysql"
    end

    # *url* for `DB.open`, under the driver the project uses.
    def self.url(url : String) : String
      project_driver == "cql/mysql" ? url.sub(/\Amysql:/, "#{SCHEME}:") : url
    end
  end
end
