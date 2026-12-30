module AzuCLI
  module Commands
    # The names a project's module cannot have. The app is `module <Name>` at the top level with `include Azu` in it, so
    # a name Crystal or a library gives a class does not compile, and one of Azu's own types (`Cache`, `Router`) hides it.
    # Found by building a generated web app under every such name: the ones missing here (`Session`, `Http`) work.
    TAKEN_MODULE_NAMES = Set{
      "Access", "AccessLog", "AlwaysInline", "App", "ArgumentError", "Array", "AssetConfiguration", "AsyncLogging",
      "Atomic", "AuditConfiguration", "Auth", "Authly", "Azu", "BareRequest", "Bool", "Box", "Bytes", "Cache",
      "CachedEnvironment", "CallConvention", "Channel", "Char", "Class", "Clock", "Component", "Components",
      "Configuration", "ConnectionGate", "ConnectionPool", "Crinja", "Crystal", "DatabaseAdapter",
      "DatabaseConfiguration", "DeclaredEndpoints", "Deprecated", "Deque", "Dev", "DevelopmentTools", "Digest", "Dir",
      "DivisionByZeroError", "Doc", "Endpoint", "Enum", "Enumerable", "Env", "Environment", "Errno", "Error",
      "ErrorContext", "ErrorEnvelopeConfiguration", "ErrorFormat", "ErrorReport", "ErrorReporter", "ErrorStore",
      "Exception", "ExceptionPage", "Experimental", "Extern", "Fiber", "FiberScope", "FiberThread", "File", "Flags",
      "Float", "Float32", "Float64", "Handler", "HandlerPipeline", "Hash", "HeadOutput", "Health", "Helpers",
      "Hygiene", "HygieneConfiguration", "I18nConfiguration", "IndexError", "Instrumentation", "Int", "Int128",
      "Int16", "Int32", "Int64", "Int8", "InvalidByteSequenceError", "Iterator", "JobMetric", "JobStore", "Json",
      "JsonPerformanceReporter", "KeyError", "LimitedSocket", "Link", "Log", "LogBudget", "LogFormat",
      "LogPerformanceReporter", "LogText", "Markup", "Method", "Mutex", "Naked", "NamedTuple", "Negotiation", "Nil",
      "NilAssertionError", "NoInline", "NoReturn", "NotImplementedError", "Number", "Object", "OptionParser",
      "OverflowError", "Packed", "Params", "Path", "PerformanceMetrics", "PerformanceMonitoringManager",
      "PerformanceReportScheduler", "PerformanceReportService", "PerformanceReporter", "Pointer", "Policy", "Pool",
      "PoolSnapshot", "Presence", "PrettyPrint", "Primitive", "Proc", "Process", "PubSub", "QueryAnalysis",
      "QueryMetric", "QueryStore", "Raises", "Range", "Redis", "Reference", "ReferenceStorage", "Regex", "Request",
      "RequestClock", "RequestContext", "RequestStream", "RequestValidation", "Response", "ReturnsTwice", "Routable",
      "RouteOptions", "Router", "RuntimeError", "Schema", "SemanticVersion", "ServerLimits",
      "ServerLimitsConfiguration", "SessionAdapter", "Set", "Signal", "Slice", "Socket", "Spark", "SqlResult",
      "StaticArray", "String", "StringPool", "Struct", "Structured", "Symbol", "TargetFeature", "Templates", "Thread",
      "ThreadLocal", "ThreadedServer", "Time", "TransactionMetric", "Tuple", "TypeCastError", "Unicode", "Union",
      "UploadConfiguration", "VaList", "ValidationErrorMode", "Validator", "Value", "Vary", "Verified", "Verify",
      "Void", "WaitGroup", "WasiError", "WeakRef", "WebSocketConfiguration", "WinError",
    }
  end
end
