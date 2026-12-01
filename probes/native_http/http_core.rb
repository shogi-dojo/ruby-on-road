# Shared parts of the benchmark servers: the compared apps and a thread-per-connection mode.
# The event loop itself is Road::Server (lib/road/server.rb). server_event.rb uses only
# that loop, so Spinel links its single-threaded runtime; server.rb adds LOOP=thread.
require "socket"
require_relative "../frameworks/static_roda/lib/static_roda"
require_relative "../frameworks/static_roda/lib/static_roda/plugins/default_headers"
require_relative "../../lib/road"
require_relative "../../lib/road/server"

class HelloApp < StaticRoda
  extend StaticRoda::Plugins::DefaultHeaders::ClassMethods
  include StaticRoda::Plugins::DefaultHeaders::InstanceMethods

  default_headers "content-type" => "text/plain"

  route do |r|
    r.get("hello", String) { |name| "Hello, #{name}!" }
  end
end

class RoadHelloApp < Road
  get "/hello/:name" do |_req, res, name|
    res.text "Hello, #{name}!"
  end

  post "/echo" do |req, res|
    res.text req.body
  end
end

# Road::Server handler that picks one of the compared apps by name.
# APP=road|static_roda|inline. PATH_MODE=env routes StaticRoda through call(env)
# (Rack triple) for comparison with the direct serve paths, which build no env Hash.
class BenchHandler
  def initialize(app)
    @app = app
    @env_path = ENV["PATH_MODE"] == "env"
  end

  # Only Road reads request headers; the others skip slicing the head.
  def needs_head
    @app == "road"
  end

  def respond(method, target, head, body, out)
    return RoadHelloApp.handler.respond(method, target, head, body, out) if @app == "road"
    q = target.index("?")
    path = q ? target[0, q] : target
    query = q ? target[q + 1, target.length - q - 1] : ""
    if @app == "inline"
      if method == "GET" && path.start_with?("/hello/") && path.length > 7
        res_body = "Hello, #{path[7, path.length - 7]}!"
        out << "HTTP/1.1 200 OK\r\ncontent-type: text/plain\r\ncontent-length: " << res_body.bytesize.to_s << "\r\n\r\n" << res_body
      else
        out << "HTTP/1.1 404 Not Found\r\ncontent-length: 0\r\n\r\n"
      end
      return out
    end
    if @env_path
      env = {"REQUEST_METHOD" => method, "PATH_INFO" => path, "SCRIPT_NAME" => "", "QUERY_STRING" => query}
      status, headers, parts = HelloApp.call(env)
      return StaticRoda.write_http(out, status, headers, parts)
    end
    HelloApp.serve(method, path, query, out)
  end
end

# Serves one keep-alive connection with blocking reads (LOOP=thread in server.rb);
# supports pipelined requests and Content-Length bodies.
def serve(sock, handler)
  buf = +""
  while true
    head_end = buf.index("\r\n\r\n")
    while head_end.nil?
      chunk = sock.readpartial(16384) rescue nil
      return if chunk.nil?
      buf << chunk
      head_end = buf.index("\r\n\r\n")
    end
    line_end = buf.index("\r\n")
    line = buf[0, line_end]
    close = Road::Server.close_requested?(buf, head_end)
    cl = Road::Server.content_length(buf, head_end)
    if cl < 0
      sock.write(Road::Server::BAD_REQUEST) rescue nil
      return
    end
    body_start = head_end + 4
    while buf.bytesize < body_start + cl
      chunk = sock.readpartial(16384) rescue nil
      return if chunk.nil?
      buf << chunk
    end
    head = head_end > line_end + 2 ? buf[line_end + 2, head_end - line_end - 2] : ""
    body = cl > 0 ? buf.byteslice(body_start, cl) : ""
    next_pos = body_start + cl
    buf = next_pos == buf.bytesize ? +"" : buf.byteslice(next_pos, buf.bytesize - next_pos)
    sp1 = line.index(" ")
    sp2 = sp1 ? line.index(" ", sp1 + 1) : nil
    if sp1.nil? || sp2.nil?
      sock.write(Road::Server::BAD_REQUEST) rescue nil
      return
    end
    sock.write(handler.respond(line[0, sp1], line[sp1 + 1, sp2 - sp1 - 1], head, body, +""))
    return if close
  end
rescue SystemCallError, IOError
  nil
ensure
  sock.close rescue nil
end

def bench_handler
  app = ENV.fetch("APP", "static_roda")
  $stdout.puts "app=#{app}"
  BenchHandler.new(app)
end
