# In-process throughput: call the Rack app directly, no server or socket.
# usage: ruby inprocess.rb NAME [seconds]
require_relative "apps"

app = APPS.fetch(ARGV[0])
seconds = (ARGV[1] || 3).to_f
env = {"REQUEST_METHOD" => "GET", "PATH_INFO" => "/hello/Ada", "SCRIPT_NAME" => "",
       "QUERY_STRING" => "", "SERVER_NAME" => "localhost", "SERVER_PORT" => "80",
       "rack.input" => StringIO.new, "rack.url_scheme" => "http"}
call = -> { s, _h, b = app.call(env.dup); raise "bad #{s}" unless s == 200; b.each { |_| }; b.close if b.respond_to?(:close) }
deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 1
call.() while Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline  # warm up
n = 0
start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
finish = start + seconds
while (now = Process.clock_gettime(Process::CLOCK_MONOTONIC)) < finish
  100.times { call.() }
  n += 100
end
elapsed = now - start
printf "%-18s %s %10.0f req/s %7.2f us/req\n", ARGV[0], (defined?(RubyVM::YJIT) && RubyVM::YJIT.enabled? ? "yjit" : "interp"), n / elapsed, elapsed / n * 1e6
