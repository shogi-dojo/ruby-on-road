# Road::Server: a plain-Ruby HTTP/1.1 keep-alive server for CRuby and Spinel native.
#
# One event loop per process, never a Thread, so Spinel links its single-threaded
# runtime. Native builds use epoll or kqueue and raw descriptors
# (lib/road/transport.rb); CRuby uses TCPSocket and IO.select. WORKERS forked
# processes share the listener.
#
#   Road::Server.from_env(App.handler).run   # BIND, PORT, WORKERS, IDLE_TIMEOUT
#
# The handler is any object with
#   respond(method, target, headers, body, out)   # append the HTTP response to out
# where headers is the raw header block. Road apps pass App.handler, their router.
#
# Limits for a public box: a head over MAX_HEAD bytes gets 431, a body over
# MAX_BODY bytes (64 KiB; the MAX_BODY env var raises it, e.g. for uploads) gets 413, and a connection idle for IDLE_TIMEOUT seconds is
# closed. SIGTERM exits 0 after stopping the workers.
require "socket"
require_relative "transport"

class Road
  class Server
    BAD_REQUEST = "HTTP/1.1 400 Bad Request\r\ncontent-length: 0\r\nconnection: close\r\n\r\n"
    HEAD_TOO_LARGE = "HTTP/1.1 431 Request Header Fields Too Large\r\ncontent-length: 0\r\nconnection: close\r\n\r\n"
    BODY_TOO_LARGE = "HTTP/1.1 413 Content Too Large\r\ncontent-length: 0\r\nconnection: close\r\n\r\n"
    MAX_HEAD = 8192
    MAX_BODY = 65536
    BACKLOG = 1024     # the kernel caps it (somaxconn: 128 on macOS, 4096 on recent Linux)
    ACCEPT_BATCH = 256 # connections accepted per wake before serving ready sockets
    CONTENT_LENGTH = /^content-length:[ \t]*(-?\d+)/i
    CONNECTION_CLOSE = /^connection:[^\r\n]*close/i

    def self.content_length(headers)
      headers[CONTENT_LENGTH, 1]&.to_i || 0
    end

    def self.close_requested?(headers)
      headers.match?(CONNECTION_CLOSE)
    end

    # Builds a server from BIND, PORT, WORKERS, IDLE_TIMEOUT and MAX_BODY in ENV.
    def self.from_env(handler)
      new(handler, ENV.fetch("BIND", "127.0.0.1"), ENV.fetch("PORT", "4592").to_i,
          ENV.fetch("WORKERS", "1").to_i, ENV.fetch("IDLE_TIMEOUT", "10").to_f,
          ENV.fetch("MAX_BODY", MAX_BODY.to_s).to_i)
    end

    def initialize(handler, host, port, workers, idle_timeout = 10.0, max_body = MAX_BODY)
      @handler = handler
      @host = host
      @port = port
      @workers = workers
      @idle_timeout = idle_timeout
      @max_body = max_body
    end

    # Serves every complete request (head plus Content-Length body) in buf, appending
    # the responses to out. Returns the bytes of an unfinished request, or nil when
    # the connection must close.
    def drain(buf, out)
      loop do
        head_end = buf.index("\r\n\r\n")
        return buf.bytesize > MAX_HEAD ? reject(out, HEAD_TOO_LARGE) : buf if head_end.nil?
        return reject(out, HEAD_TOO_LARGE) if head_end > MAX_HEAD

        line_end = buf.index("\r\n")
        request_line = buf.byteslice(0, line_end)
        headers = buf.byteslice(line_end + 2, head_end - line_end - 2) || ""
        length = Server.content_length(headers)
        return reject(out, BAD_REQUEST) if length.negative?
        return reject(out, BODY_TOO_LARGE) if length > @max_body

        body_start = head_end + 4
        return buf if buf.bytesize < body_start + length

        method, target, version = request_line.split(" ", 3)
        return reject(out, BAD_REQUEST) if version.nil?

        body = buf.byteslice(body_start, length)
        buf = buf.byteslice(body_start + length, buf.bytesize)
        @handler.respond(method, target, headers, body, out)
        return nil if Server.close_requested?(headers)
      end
    end

    def reject(out, response)
      out << response
      nil
    end

    # Mummy-style loop: one poller watches every socket and the loop reads only the
    # ready ones, so an idle keep-alive socket costs no read attempt.
    # Wakes at least once a second to close connections idle past @idle_timeout.
    def event_loop(server)
      if RUBY_ENGINE == "spinel"
        net = Road::NativeTransport.new
      else
        net = Road::SelectTransport.new
      end
      net.listen(server)
      listener = server.fileno
      bufs = {}
      seen = {}
      tick = @idle_timeout < 1.0 ? @idle_timeout : 1.0
      next_sweep = Process.clock_gettime(Process::CLOCK_MONOTONIC) + tick
      while true
        ready = net.wait(tick)
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        if now >= next_sweep
          sweep_idle(net, bufs, seen, now)
          next_sweep = now + tick
        end
        ready.each do |fd|
          if fd == listener
            # Drain the accept queue: one accept per wake lets a connection burst
            # overflow the listen backlog, and clients then see connect timeouts.
            accepted = 0
            while accepted < ACCEPT_BATCH
              client = net.accept
              break if client < 0
              bufs[client] = ""
              seen[client] = now
              accepted += 1
            end
            next
          end
          next unless bufs.key?(fd)
          seen[fd] = now
          chunk = net.read(fd)
          next if chunk == ""
          rest = nil
          if chunk
            out = +""
            pending = bufs[fd]
            rest = drain(pending.empty? ? chunk : pending + chunk, out)
            rest = nil if !out.empty? && !net.write(fd, out)
          end
          if rest.nil?
            close_conn(net, bufs, seen, fd)
          else
            bufs[fd] = rest
          end
        end
      end
    end

    def close_conn(net, bufs, seen, fd)
      bufs.delete(fd)
      seen.delete(fd)
      net.close(fd)
    end

    # Closes every client connection idle for at least @idle_timeout seconds.
    def sweep_idle(net, bufs, seen, now)
      idle = []
      seen.each { |fd, last| idle << fd if now - last >= @idle_timeout }
      idle.each { |fd| close_conn(net, bufs, seen, fd) }
    end

    # Listens and runs the event loop in @workers forked processes sharing the listener.
    # A block with yield inside fork is refused by Spinel, so fork calls a method.
    # SIGTERM (systemd stop) exits 0; the parent first passes it on to its workers.
    # The parent restarts a worker that exits on its own.
    def run
      server = TCPServer.new(@host, @port)
      server.listen(BACKLOG)
      $stdout.puts "listening on #{@host}:#{@port} workers=#{@workers} engine=#{RUBY_ENGINE}"
      $stdout.flush
      if @workers > 1
        pids = []
        @workers.times { pids << fork { worker(server) } }
        Signal.trap("TERM") do
          pids.each { |pid| Process.kill("TERM", pid) rescue nil }
          pids.each { |pid| Process.wait(pid) rescue nil }
          exit 0
        end
        supervise(server, pids)
      else
        worker(server)
      end
    end

    # Replaces a worker that exits on its own (a crash, an OOM kill), after a one-second
    # pause so a worker that dies while starting cannot spin the parent.
    def supervise(server, pids)
      loop do
        pid, status = Process.wait2
        i = pids.index(pid)
        next if i.nil?
        how = status.exitstatus.nil? ? "on a signal" : "with status #{status.exitstatus}"
        $stderr.puts "worker #{pid} exited #{how}; starting another"
        sleep 1
        pids[i] = fork { worker(server) }
      end
    end

    def worker(server)
      Signal.trap("TERM") { exit 0 }
      event_loop(server)
    end
  end
end
