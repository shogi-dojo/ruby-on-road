# Road::Server: a plain-Ruby HTTP/1.1 keep-alive server for CRuby and Spinel native.
#
# One event loop per process, never a Thread, so Spinel links its single-threaded
# runtime (no scheduler, no thread-local lookups). Native builds poll with epoll or
# kqueue (lib/road/poller.rb), CRuby with IO.select. Scale with WORKERS forked
# processes sharing the listener.
#
#   require "road/server"   # via require_relative in the app's bin/server.rb
#   Road::Server.new(App.handler, "127.0.0.1", 4592, 1).run
#
# The handler is any object with
#   respond(method, target, head, body, out)  # append the HTTP response to out
#   needs_head                                # true to receive the raw header block
# Road apps pass App.handler, their router.
#
# Limits for a public box: a head over MAX_HEAD bytes gets 431, a body over
# MAX_BODY bytes gets 413, and a connection idle for IDLE_TIMEOUT seconds
# (ENV, default 10) is closed. SIGTERM exits 0 after stopping the workers.
require "socket"
require_relative "poller"

class Road
  class Server
    BAD_REQUEST = "HTTP/1.1 400 Bad Request\r\ncontent-length: 0\r\nconnection: close\r\n\r\n"
    HEAD_TOO_LARGE = "HTTP/1.1 431 Request Header Fields Too Large\r\ncontent-length: 0\r\nconnection: close\r\n\r\n"
    BODY_TOO_LARGE = "HTTP/1.1 413 Content Too Large\r\ncontent-length: 0\r\nconnection: close\r\n\r\n"
    MAX_HEAD = 8192
    MAX_BODY = 65536
    BACKLOG = 1024     # the kernel caps it (somaxconn: 128 on macOS, 4096 on recent Linux)
    ACCEPT_BATCH = 256 # connections accepted per wake before serving ready sockets

    # Parses Content-Length from the head (bytes before head_end), returning 0 when absent.
    # Checks the "ontent-" / "ONTENT-" tails first so GET heads allocate nothing.
    def self.content_length(buf, head_end)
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

    # True when the head (bytes before head_end) carries "Connection: close", in any case.
    # Looks for the "onnection:" tail first so the common keep-alive head allocates nothing.
    def self.close_requested?(buf, head_end)
      i = buf.index("onnection:")
      i = buf.index("ONNECTION:") if i.nil?
      return false if i.nil? || i > head_end
      value_end = buf.index("\r\n", i)
      buf[i, value_end - i].downcase.include?("close")
    end

    # Builds a server from BIND, PORT and WORKERS in ENV.
    def self.from_env(handler)
      new(handler, ENV.fetch("BIND", "127.0.0.1"), ENV.fetch("PORT", "4592").to_i,
          ENV.fetch("WORKERS", "1").to_i, ENV.fetch("IDLE_TIMEOUT", "10").to_f)
    end

    def initialize(handler, host, port, workers, idle_timeout = 10.0)
      @handler = handler
      @host = host
      @port = port
      @workers = workers
      @idle_timeout = idle_timeout
    end

    # Consumes every complete request (head + Content-Length body) in buf, appending
    # responses to out. Returns the unconsumed rest, or nil when the connection must close.
    def drain(buf, out)
      while true
        head_end = buf.index("\r\n\r\n")
        if head_end.nil?
          return buf if buf.bytesize <= MAX_HEAD
          out << HEAD_TOO_LARGE
          return nil
        end
        if head_end > MAX_HEAD
          out << HEAD_TOO_LARGE
          return nil
        end
        cl = Server.content_length(buf, head_end)
        if cl < 0
          out << BAD_REQUEST
          return nil
        end
        if cl > MAX_BODY
          out << BODY_TOO_LARGE
          return nil
        end
        body_start = head_end + 4
        return buf if cl > 0 && buf.bytesize < body_start + cl
        line_end = buf.index("\r\n")
        line = buf[0, line_end]
        close = Server.close_requested?(buf, head_end)
        head = (@handler.needs_head && head_end > line_end + 2) ? buf[line_end + 2, head_end - line_end - 2] : ""
        body = cl > 0 ? buf.byteslice(body_start, cl) : ""
        next_pos = body_start + cl
        buf = next_pos == buf.bytesize ? "" : buf.byteslice(next_pos, buf.bytesize - next_pos)
        sp1 = line.index(" ")
        sp2 = sp1 ? line.index(" ", sp1 + 1) : nil
        if sp1.nil? || sp2.nil?
          out << BAD_REQUEST
          return nil
        end
        @handler.respond(line[0, sp1], line[sp1 + 1, sp2 - sp1 - 1], head, body, out)
        return nil if close
      end
    end

    # Mummy-style loop: one poller watches every socket and the loop reads only the
    # ready ones, so an idle keep-alive socket costs no read attempt. Native builds
    # poll with epoll/kqueue (Road::EventPoller), CRuby with IO.select.
    # Wakes at least once a second to close connections idle past @idle_timeout.
    def event_loop(server)
      if RUBY_ENGINE == "spinel"
        poller = Road::EventPoller.new
      else
        poller = Road::SelectPoller.new
      end
      poller.add(server)
      conns = {}
      bufs = {}
      seen = {}
      tick = @idle_timeout < 1.0 ? @idle_timeout : 1.0
      next_sweep = Process.clock_gettime(Process::CLOCK_MONOTONIC) + tick
      while true
        ready = poller.wait(tick)
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        if now >= next_sweep
          sweep_idle(poller, conns, bufs, seen, now)
          next_sweep = now + tick
        end
        ready.each do |io|
          if io == server
            # Drain the accept queue: one accept per wake lets a connection burst
            # overflow the listen backlog, and clients then see connect timeouts.
            accepted = 0
            while accepted < ACCEPT_BATCH
              sock = server.accept_nonblock(exception: false)
              break if sock == :wait_readable
              fd = sock.fileno
              poller.add(sock)
              conns[fd] = sock
              bufs[fd] = +""
              seen[fd] = now
              accepted += 1
            end
            next
          end
          fd = io.fileno
          seen[fd] = now
          # The poller said readable, so readpartial returns at once; read_nonblock
          # would also pay an fcntl per call to set O_NONBLOCK.
          chunk = io.readpartial(16384) rescue nil
          rest = nil
          out = +""
          if chunk
            pending = bufs[fd]
            rest = drain(pending.empty? ? chunk : pending + chunk, out)
            begin
              io.write(out) unless out.empty?
            rescue SystemCallError, IOError
              rest = nil
            end
          end
          if rest.nil?
            close_conn(poller, conns, bufs, seen, io)
          else
            bufs[fd] = rest
          end
        end
      end
    end

    def close_conn(poller, conns, bufs, seen, io)
      fd = io.fileno
      poller.delete(io)
      conns.delete(fd)
      bufs.delete(fd)
      seen.delete(fd)
      io.close rescue nil
    end

    # Closes every client connection idle for at least @idle_timeout seconds.
    def sweep_idle(poller, conns, bufs, seen, now)
      idle = []
      seen.each { |fd, last| idle << fd if now - last >= @idle_timeout }
      idle.each do |fd|
        io = conns[fd]
        close_conn(poller, conns, bufs, seen, io) if io
      end
    end

    # Listens and runs the event loop in @workers forked processes sharing the listener.
    # A block with yield inside fork is refused by Spinel, so fork calls a method.
    # SIGTERM (systemd stop) exits 0; the parent first passes it on to its workers.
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
        pids.each { |pid| Process.wait(pid) }
      else
        worker(server)
      end
    end

    def worker(server)
      Signal.trap("TERM") { exit 0 }
      event_loop(server)
    end
  end
end
