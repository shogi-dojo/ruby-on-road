# Transport checks for Road::Server, run against the CRuby app or its native build.
# Prints one line per check; the two runtimes must print the same lines.
#
#   ruby probes/server/check.rb ruby probes/server/app.rb
#   ruby probes/server/check.rb build/server-app
require "socket"

PORT = 4600 + rand(300)
ENV_VARS = {"PORT" => PORT.to_s, "IDLE_TIMEOUT" => "1"}.freeze

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

def start(command, workers)
  pid = Process.spawn(ENV_VARS.merge("WORKERS" => workers.to_s), *command, out: File::NULL, err: File::NULL)
  deadline = now + 10
  begin
    TCPSocket.new("127.0.0.1", PORT).close
  rescue Errno::ECONNREFUSED
    abort "server did not start" if now > deadline
    sleep 0.05
    retry
  end
  pid
end

# Sends data and returns everything read until EOF or timeout, plus seconds waited.
def exchange(data, timeout: 3, chunks: 1)
  sock = TCPSocket.new("127.0.0.1", PORT)
  t0 = now
  slice = (data.bytesize + chunks - 1) / [chunks, 1].max
  data.bytes.each_slice([slice, 1].max) { |part| sock.write(part.pack("C*")) rescue break } unless data.empty?
  out = +""
  while (ready = IO.select([sock], nil, nil, timeout - (now - t0))) && ready
    chunk = sock.readpartial(65536) rescue break
    out << chunk
  end
  [out, now - t0]
ensure
  sock&.close
end

def status_lines(out) = out.scan(%r{HTTP/1\.1 \d{3}[^\r]*}).join(", ")

def check(label, value) = puts("#{label}: #{value}")

def run_checks(command)
  pid = start(command, 1)
  get = "GET /hello/Ada HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n"
  out, = exchange(get)
  check "get", "#{status_lines(out)} | #{out.split("\r\n\r\n", 2)[1]}"
  out, = exchange("GET /hello/A HTTP/1.1\r\nHost: x\r\n\r\n" + get)
  check "pipelined", status_lines(out)
  out, = exchange("GET /hello/A HTTP/1.1\r\nX-Pad: #{"a" * 9000}\r\n\r\n", chunks: 4)
  check "head over 8 KiB", status_lines(out)
  out, = exchange("GET /hello/A HTTP/1.1\r\nX-Pad: #{"a" * 9000}", chunks: 4)
  check "unterminated head over 8 KiB", status_lines(out)
  out, = exchange("POST /echo HTTP/1.1\r\nContent-Length: 65537\r\n\r\n")
  check "body over 64 KiB", status_lines(out)
  out, = exchange("POST /echo HTTP/1.1\r\nContent-Length: 65536\r\nConnection: close\r\n\r\n" + "b" * 65536, chunks: 8)
  check "body at 64 KiB", "#{status_lines(out)} | #{out.split("\r\n\r\n", 2)[1]}"
  out, waited = exchange("", timeout: 4)
  check "idle socket", "closed=#{waited < 3.5} within_2.5s=#{waited <= 2.5} bytes=#{out.bytesize}"
  out, waited = exchange("GET /hello/A HTTP/1.1\r\nHost:", timeout: 4)
  check "half-sent head", "closed=#{waited < 3.5} bytes=#{out.bytesize}"
  check "burst of 200 connections", burst(200)
  stop(pid, "sigterm")
  pid = start(command, 2)
  check "killed worker", replaced_worker(pid)
  stop(pid, "sigterm with 2 workers")
end

# Kills one of the parent's two workers and checks that the parent starts another.
def replaced_worker(parent)
  children = -> { `pgrep -P #{parent}`.split.map(&:to_i) }
  victim = children.call.first or return "no workers found"
  Process.kill("KILL", victim)
  deadline = now + 5
  sleep 0.1 until (now > deadline) || (children.call.size == 2 && !children.call.include?(victim))
  ok = 20.times.count { exchange("GET /hello/A HTTP/1.1\r\nConnection: close\r\n\r\n").first.start_with?("HTTP/1.1 200") }
  "replaced=#{!children.call.include?(victim)} workers=#{children.call.size} ok=#{ok}/20"
end

# Opens count connections at once (beyond macOS's 128 backlog), then sends one request
# on each and counts the 200 responses.
def burst(count)
  socks = []
  connected = 0
  count.times do
    sock = Socket.new(:INET, :STREAM)
    begin
      sock.connect_nonblock(Socket.sockaddr_in(PORT, "127.0.0.1"))
    rescue IO::WaitWritable, Errno::EINPROGRESS
    end
    socks << sock
  end
  ok = 0
  socks.each do |sock|
    next unless IO.select(nil, [sock], nil, 3)
    begin
      sock.connect_nonblock(Socket.sockaddr_in(PORT, "127.0.0.1"))
    rescue Errno::EISCONN
    rescue SystemCallError
      next
    end
    connected += 1
    sock.write("GET /hello/b HTTP/1.1\r\nConnection: close\r\n\r\n")
  end
  socks.each do |sock|
    out = +""
    while IO.select([sock], nil, nil, 5)
      chunk = sock.readpartial(4096) rescue break
      out << chunk
    end
    ok += 1 if out.start_with?("HTTP/1.1 200")
  end
  "connected=#{connected} ok=#{ok}"
ensure
  socks&.each { |s| s.close rescue nil }
end

def stop(pid, label)
  Process.kill("TERM", pid)
  deadline = now + 3
  status = nil
  until status || now > deadline
    status = Process.wait2(pid, Process::WNOHANG)&.last
    sleep 0.02 unless status
  end
  if status.nil?
    Process.kill("KILL", pid)
    Process.wait(pid)
  end
  check label, status ? "exit=#{status.exitstatus.inspect} signaled=#{status.signaled?}" : "still running after 3 s"
end

abort "usage: check.rb COMMAND..." if ARGV.empty?
run_checks(ARGV)
