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
require "socket"

class Road
  class Server
    BAD_REQUEST = "HTTP/1.1 400 Bad Request\r\ncontent-length: 0\r\nconnection: close\r\n\r\n"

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
          ENV.fetch("WORKERS", "1").to_i)
    end

    def initialize(handler, host, port, workers)
      @handler = handler
      @host = host
      @port = port
      @workers = workers
    end

    # Consumes every complete request (head + Content-Length body) in buf, appending
    # responses to out. Returns the unconsumed rest, or nil when the connection must close.
    def drain(buf, out)
      while true
        head_end = buf.index("\r\n\r\n")
        return buf if head_end.nil?
        cl = Server.content_length(buf, head_end)
        if cl < 0
          out << BAD_REQUEST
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
    def event_loop(server)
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
            io.close rescue nil
          else
            bufs[fd] = rest
          end
        end
      end
    end

    # Listens and runs the event loop in @workers forked processes sharing the listener.
    # A block with yield inside fork is refused by Spinel, so fork calls a method.
    def run
      server = TCPServer.new(@host, @port)
      $stdout.puts "listening on #{@host}:#{@port} workers=#{@workers} engine=#{RUBY_ENGINE}"
      $stdout.flush
      if @workers > 1
        pids = []
        @workers.times { pids << fork { event_loop(server) } }
        pids.each { |pid| Process.wait(pid) }
      else
        event_loop(server)
      end
    end
  end
end
