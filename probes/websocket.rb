require_relative '../lib/road/server'

class EchoSocket
  def opened(socket) = socket.send_text('opened')
  def received(socket, data) = socket.send_binary(data)
  def closed(_socket) = nil
end

class SocketApp < Road
  get('/up') { { ok: true } }
  get('/echo') { websocket(EchoSocket.new) }
end

Road::Server.from_env(SocketApp.handler).run
