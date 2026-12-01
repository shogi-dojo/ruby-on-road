# Road::Server: a plain-Ruby HTTP/1.1 keep-alive server for CRuby and Spinel native.
#
# One IO.select event loop per process, never a Thread, so Spinel links its
# single-threaded runtime (no scheduler, no thread-local lookups). Scale with
# WORKERS forked processes sharing the listener.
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

    # Mummy-style loop: one thread watches every socket with IO.select and reads
    # only the ready ones, so an idle keep-alive socket costs no read attempt.
    # Wakes at least once a second to close connections idle past @idle_timeout.
    def event_loop(server)
      ios = [server]
      bufs = {}
      seen = {}
      tick = @idle_timeout < 1.0 ? @idle_timeout : 1.0
      next_sweep = Process.clock_gettime(Process::CLOCK_MONOTONIC) + tick
      while true
        ready = IO.select(ios, nil, nil, tick)
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        if now >= next_sweep
          sweep_idle(ios, bufs, seen, now)
          next_sweep = now + tick
        end
        next if ready.nil?
        ready[0].each do |io|
          if io == server
            # Drain the accept queue: one accept per wake lets a connection burst
            # overflow the listen backlog, and clients then see connect timeouts.
            accepted = 0
            while accepted < ACCEPT_BATCH
              sock = server.accept_nonblock(exception: false)
              break if sock == :wait_readable
              ios << sock
              bufs[sock.fileno] = +""
              seen[sock.fileno] = now
              accepted += 1
            end
            next
          end
          fd = io.fileno
          seen[fd] = now
          # select said readable, so readpartial returns at once; read_nonblock would
          # also pay an fcntl per call to set O_NONBLOCK.
          chunk = io.readpartial(16384) rescue nil
          rest = nil
          out = +""
          if chunk
            rest = drain(bufs[fd] + chunk, out)
            begin
              io.write(out) unless out.empty?
            rescue SystemCallError, IOError
              rest = nil
            end
          end
          if rest.nil?
            ios.delete(io)
            bufs.delete(fd)
            seen.delete(fd)
            io.close rescue nil
          else
            bufs[fd] = rest
          end
        end
      end
    end

    # Closes every client socket (ios[1..]) idle for at least @idle_timeout seconds.
    def sweep_idle(ios, bufs, seen, now)
      i = ios.length - 1
      while i >= 1
        io = ios[i]
        fd = io.fileno
        last = seen[fd]
        if last && now - last >= @idle_timeout
          ios.delete_at(i)
          bufs.delete(fd)
          seen.delete(fd)
          io.close rescue nil
        end
        i -= 1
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
