require "./documents"
require "../termination"
require "./deployment"
require "./tunnel"

module AzuCLI::Remote
  # Yields the deployment at *url*, or the one an SSH host has on *port*, and closes what it opened. *cleanup* runs first, also when
  # the command is interrupted.
  def self.reach(ssh : String, url : String?, port : Int32, cleanup : -> = -> { }, & : Deployment -> T) : T forall T
    raise ArgumentError.new("Give --ssh HOST or --url URL, and not both") if ssh.presence.nil? == url.presence.nil?
    return Termination.with(cleanup) { yield Deployment.at(URI.parse(url)) } if url = url.presence

    tunnel = Tunnel.new(ssh, port)
    close = -> { cleanup.call rescue nil; tunnel.stop }
    Termination.with(close) do
      tunnel.start
      yield Deployment.at(tunnel.socket)
    ensure
      tunnel.stop
    end
  end
end
