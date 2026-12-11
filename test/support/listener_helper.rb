require 'io/endpoint/bound_endpoint'

module ListenerHelper
  def listener
    @listener ||= IO::Endpoint.tcp('127.0.0.1', 0).bound(close_on_exec: true)
  end

  def listener_port
    listener.sockets.first.local_address.ip_port
  end

  def around(&)
    super
  ensure
    @listener&.close
  end
end
