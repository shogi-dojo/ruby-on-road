# Minimal HTTP/1.1 keep-alive server in plain Ruby, for CRuby and Spinel native.
# LOOP=thread (default): one thread per connection; Spinel runs threads on all cores
# with no GVL. LOOP=event: Road::Server's IO.select loop. WORKERS > 1 forks processes.
#
#   APP=road|static_roda|inline  LOOP=thread|event  PORT=4592  WORKERS=1  ruby server.rb
require_relative "http_core"

def thread_loop(listener, handler)
  while true
    sock = listener.accept
    Thread.new(sock) { |s| serve(s, handler) }
  end
end

handler = bench_handler
if ENV["LOOP"] == "event"
  Road::Server.from_env(handler).run
else
  port = ENV.fetch("PORT", "4592").to_i
  workers = ENV.fetch("WORKERS", "1").to_i
  listener = TCPServer.new(ENV.fetch("BIND", "127.0.0.1"), port)
  $stdout.puts "listening on port #{port} loop=thread workers=#{workers} engine=#{RUBY_ENGINE}"
  $stdout.flush
  if workers > 1
    pids = []
    workers.times { pids << fork { thread_loop(listener, handler) } }
    pids.each { |pid| Process.wait(pid) }
  else
    thread_loop(listener, handler)
  end
end
