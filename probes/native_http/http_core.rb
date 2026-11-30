# Shared parts of the native HTTP servers: request parsing, the app, the IO.select loop.
# server.rb adds a thread per connection; server_event.rb uses only the event loop, so
# Spinel links its single-threaded runtime (no scheduler, no thread-local lookups).
require "socket"
require_relative "../frameworks/static_roda/lib/static_roda"
require_relative "../frameworks/static_roda/lib/static_roda/plugins/default_headers"
require_relative "../road/lib/road"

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

ENV_PATH = ENV["PATH_MODE"] == "env"

# Appends the response for one parsed request line to out.
# PATH_MODE=env routes through HelloApp.call(env) (Rack triple) for comparison with the
# direct StaticRoda.serve and Road.serve paths, which build no env Hash.
def respond(app, method, target, head, body, out)
  q = target.index("?")
  path = q ? target[0, q] : target
  query = q ? target[q + 1, target.length - q - 1] : ""
  if app == "road"
    return RoadHelloApp.serve(method, path, query, head, body, out)
  end
  if app == "inline"
    if method == "GET" && path.start_with?("/hello/") && path.length > 7
      res_body = "Hello, #{path[7, path.length - 7]}!"
      out << "HTTP/1.1 200 OK\r\ncontent-type: text/plain\r\ncontent-length: " << res_body.bytesize.to_s << "\r\n\r\n" << res_body
    else
      out << "HTTP/1.1 404 Not Found\r\ncontent-length: 0\r\n\r\n"
    end
    return out
  end
  if ENV_PATH
    env = {"REQUEST_METHOD" => method, "PATH_INFO" => path, "SCRIPT_NAME" => "", "QUERY_STRING" => query}
    status, headers, parts = HelloApp.call(env)
    return StaticRoda.write_http(out, status, headers, parts)
  end
  HelloApp.serve(method, path, query, out)
end

# Parses Content-Length from the head (bytes before head_end), returning 0 when absent.
# Checks the "ontent-" / "ONTENT-" tails first so GET heads allocate nothing.
def content_length(buf, head_end)
  pos = 0
  while (i = buf.index("ontent-", pos)) && i < head_end
    if buf[i + 7, 7].downcase == "length:"
      val_end = buf.index("\r\n", i + 14)
      return (val_end && val_end <= head_end) ? buf[i + 14, val_end - i - 14].to_i : 0
    end
    pos = i + 7
  end
  pos = 0
  while (i = buf.index("ONTENT-", pos)) && i < head_end
    if buf[i + 7, 7].downcase == "length:"
      val_end = buf.index("\r\n", i + 14)
      return (val_end && val_end <= head_end) ? buf[i + 14, val_end - i - 14].to_i : 0
    end
    pos = i + 7
  end
  0
end

# Serves one keep-alive connection; supports pipelined requests and Content-Length bodies.
def serve(sock, app)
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
    close = close_requested?(buf, head_end)
    cl = content_length(buf, head_end)
    if cl < 0
      sock.write("HTTP/1.1 400 Bad Request\r\ncontent-length: 0\r\nconnection: close\r\n\r\n") rescue nil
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
      sock.write("HTTP/1.1 400 Bad Request\r\ncontent-length: 0\r\nconnection: close\r\n\r\n") rescue nil
      return
    end
    sock.write(respond(app, line[0, sp1], line[sp1 + 1, sp2 - sp1 - 1], head, body, +""))
    return if close
  end
rescue SystemCallError, IOError
  nil
ensure
  sock.close rescue nil
end

# True when the head (bytes before head_end) carries "Connection: close", in any case.
# Looks for the "onnection:" tail first so the common keep-alive head allocates nothing.
def close_requested?(buf, head_end)
  i = buf.index("onnection:")
  i = buf.index("ONNECTION:") if i.nil?
  return false if i.nil? || i > head_end
  value_end = buf.index("\r\n", i)
  buf[i, value_end - i].downcase.include?("close")
end

# Consumes every complete request (head + Content-Length body) in buf, appending responses to out.
# Returns the unconsumed rest, or nil when the connection must close afterwards.
def drain(buf, app, out)
  while true
    head_end = buf.index("\r\n\r\n")
    return buf if head_end.nil?
    cl = content_length(buf, head_end)
    if cl < 0
      out << "HTTP/1.1 400 Bad Request\r\ncontent-length: 0\r\nconnection: close\r\n\r\n"
      return nil
    end
    body_start = head_end + 4
    return buf if cl > 0 && buf.bytesize < body_start + cl
    line_end = buf.index("\r\n")
    line = buf[0, line_end]
    close = close_requested?(buf, head_end)
    head = (app == "road" && head_end > line_end + 2) ? buf[line_end + 2, head_end - line_end - 2] : ""
    body = cl > 0 ? buf.byteslice(body_start, cl) : ""
    next_pos = body_start + cl
    buf = next_pos == buf.bytesize ? "" : buf.byteslice(next_pos, buf.bytesize - next_pos)
    sp1 = line.index(" ")
    sp2 = sp1 ? line.index(" ", sp1 + 1) : nil
    if sp1.nil? || sp2.nil?
      out << "HTTP/1.1 400 Bad Request\r\ncontent-length: 0\r\nconnection: close\r\n\r\n"
      return nil
    end
    respond(app, line[0, sp1], line[sp1 + 1, sp2 - sp1 - 1], head, body, out)
    return nil if close
  end
end

# Mummy-style loop: one thread watches every socket with IO.select and reads
# only the ready ones, so an idle keep-alive socket costs no read attempt.
def event_loop(server, app)
  ios = [server]
  bufs = {}
  while true
    ready = IO.select(ios)
    next if ready.nil?
    ready[0].each do |io|
      if io == server
        sock = server.accept_nonblock(exception: false)
        next if sock == :wait_readable
        ios << sock
        bufs[sock.fileno] = +""
        next
      end
      fd = io.fileno
      # select said readable, so readpartial returns at once; read_nonblock would
      # also pay an fcntl per call to set O_NONBLOCK.
      chunk = io.readpartial(16384) rescue nil
      rest = nil
      out = +""
      if chunk
        rest = drain(bufs[fd] + chunk, app, out)
        begin
          io.write(out) unless out.empty?
        rescue SystemCallError, IOError
          rest = nil
        end
      end
      if rest.nil?
        ios.delete(io)
        bufs.delete(fd)
        io.close rescue nil
      else
        bufs[fd] = rest
      end
    end
  end
end

# Listens and runs accept_loop (defined by the entry file) in WORKERS forked processes
# sharing the listener. A block with yield inside fork is refused by Spinel.
def run_server
  app = ENV.fetch("APP", "static_roda")
  port = ENV.fetch("PORT", "4592").to_i
  workers = ENV.fetch("WORKERS", "1").to_i
  server = TCPServer.new("127.0.0.1", port)
  $stdout.puts "listening on 127.0.0.1:#{port} app=#{app} workers=#{workers} engine=#{RUBY_ENGINE}"
  $stdout.flush
  if workers > 1
    pids = []
    workers.times { pids << fork { accept_loop(server, app) } }
    pids.each { |pid| Process.wait(pid) }
  else
    accept_loop(server, app)
  end
end
