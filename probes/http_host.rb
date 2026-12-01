# Exercise a real HTTP listener and require graceful shutdown.
#
#   ruby probes/http_host.rb CONFIG
#
# CONFIG is a Rack config (.ru / .nru, run on Iodine) or a native executable that
# reads PORT. Prints "ok" when every check passes; exits nonzero with the server log
# otherwise.
require "net/http"
require "socket"

class CheckFailed < StandardError; end

def check(port, path, status, body, payload: nil, content_type: "text/plain")
  Net::HTTP.start("127.0.0.1", port, open_timeout: 2, read_timeout: 2) do |http|
    response = if payload
      http.post(path, payload, "content-type" => "text/plain")
    else
      http.get(path)
    end
    actual = [response.code.to_i, response.body.to_s.b]
    expected = [status, body.b]
    raise CheckFailed, "#{path}: expected #{expected.inspect}, got #{actual.inspect}" if actual != expected
    if status == 200 && response["content-type"] != content_type
      raise CheckFailed, "#{path}: unexpected Content-Type #{response["content-type"].inspect}"
    end
  end
end

def free_port
  server = TCPServer.new("127.0.0.1", 0)
  server.addr[1]
ensure
  server&.close
end

# Waits up to seconds for pid; returns its status or nil while it still runs.
def wait_for(pid, seconds)
  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
  loop do
    _, status = Process.wait2(pid, Process::WNOHANG)
    return status if status
    return nil if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    sleep 0.05
  end
end

def main(config)
  port = free_port
  ext = File.extname(config)
  native = ext != ".ru" && ext != ".nru"
  hello = File.basename(File.dirname(config)) == "hello"
  command = if native
    [config]
  else
    ["bundle", "exec", "ruby", "-e", 'load Gem.bin_path("iodine","iodine")', "--",
     "-w", "1", "-t", "1", "-b", "127.0.0.1", "-p", port.to_s, config]
  end
  log = File.join("build", File.basename(config) + ".server.log")
  pid = Process.spawn({"PORT" => port.to_s}, *command, out: log, err: [:child, :out])
  status = nil
  begin
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
    begin
      _, status = Process.wait2(pid, Process::WNOHANG)
      raise CheckFailed, File.read(log) if status
      if native
        check(port, "/", 200, "Hello, world!\n", content_type: "text/plain; charset=utf-8")
      elsif hello
        check(port, "/", 200, "Hello, world!")
      else
        check(port, "/", 200, "ok")
      end
    rescue Errno::ECONNREFUSED
      raise CheckFailed, "listener did not start in 5 s\n" + File.read(log) if
        Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.05
      retry
    end
    if hello
      check(port, "/hello/Ada", 200, "Hello, Ada!")
      check(port, "/hello/Grace", 200, "Hello, Grace!")
      check(port, "/missing", 404, "")
    elsif !native
      check(port, "/answer", 200, "42")
      check(port, "/missing", 404, "")
      check(port, "/echo", 200, "posted body", payload: "posted body")
    end
    check(port, "/stream", 200, "first\nsecond\n") if config.end_with?(".nru")
  ensure
    unless status
      Process.kill("TERM", pid) rescue nil
      status = wait_for(pid, 4)
      unless status
        Process.kill("KILL", pid) rescue nil
        Process.wait(pid)
        raise CheckFailed, "server ignored SIGTERM for 4 s\n" + File.read(log)
      end
    end
  end
  raise CheckFailed, File.read(log) unless status.success?
  puts "ok"
end

if $PROGRAM_NAME == __FILE__
  begin
    main(ARGV.fetch(0))
  rescue CheckFailed, SystemCallError, IOError, Net::ReadTimeout, Net::OpenTimeout, KeyError => e
    abort e.message
  end
end
