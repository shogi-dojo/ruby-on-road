# In-process throughput for the Spinel-compilable apps (no Roda), same loop as inprocess.rb.
# CRuby: ruby -I<patched cuba> -I<patched rack> inprocess_native.rb NAME
# Native: spinel ... inprocess_native.rb -o bin; NAME=cuba bin
require "stringio"
require "cuba"
require_relative "../frameworks/static_roda/lib/static_roda"
require_relative "../frameworks/static_roda/lib/static_roda/plugins/default_headers"
require_relative "../frameworks/static_roda/lib/static_roda/plugins/class_level_routing"
require_relative "../road/lib/road"

RACK_APP = lambda do |env|
  path = env["PATH_INFO"]
  if path.start_with?("/hello/") && path.length > 7
    [200, {"content-type" => "text/plain"}, ["Hello, #{path[7..]}!"]]
  else
    [404, {"content-type" => "text/plain"}, []]
  end
end

class CubaHello < Cuba
  def route
    on get, "hello/:name" do |name|
      res.write "Hello, #{name}!"
    end
  end
end

class StaticRodaTree < StaticRoda
  extend StaticRoda::Plugins::DefaultHeaders::ClassMethods
  include StaticRoda::Plugins::DefaultHeaders::InstanceMethods

  default_headers "content-type" => "text/plain"

  route do |r|
    r.get("hello", String) { |name| "Hello, #{name}!" }
  end
end

class StaticRodaMethod < StaticRoda
  extend StaticRoda::Plugins::DefaultHeaders::ClassMethods
  include StaticRoda::Plugins::DefaultHeaders::InstanceMethods

  default_headers "content-type" => "text/plain"

  def route(r)
    r.get("hello", String) { |name| "Hello, #{name}!" }
  end
end

class StaticRodaClassLevel < StaticRoda
  extend StaticRoda::Plugins::DefaultHeaders::ClassMethods
  include StaticRoda::Plugins::DefaultHeaders::InstanceMethods
  extend StaticRoda::Plugins::ClassLevelRouting::ClassMethods
  include StaticRoda::Plugins::ClassLevelRouting::InstanceMethods

  default_headers "content-type" => "text/plain"

  get("hello", String) { |name| "Hello, #{name}!" }
end

class RoadHello < Road
  get "/hello/:name" do |_req, res, name|
    res.text "Hello, #{name}!"
  end
end

def bench(name, seconds)
  env = {"REQUEST_METHOD" => "GET", "PATH_INFO" => "/hello/Ada", "SCRIPT_NAME" => "",
         "QUERY_STRING" => "", "SERVER_NAME" => "localhost", "SERVER_PORT" => "80",
         "rack.input" => StringIO.new, "rack.url_scheme" => "http"}
  n = 0
  start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  finish = start + seconds
  now = start
  while now < finish
    100.times do
      status, _headers, body = case name
                               when "cuba" then CubaHello.call(env.dup)
                               when "static_roda" then StaticRodaTree.call(env.dup)
                               when "static_roda-meth" then StaticRodaMethod.call(env.dup)
                               when "static_roda-clr" then StaticRodaClassLevel.call(env.dup)
                               when "road" then RoadHello.call(env.dup)
                               else RACK_APP.call(env.dup)
                               end
      raise "bad #{status}" unless status == 200
      body.each { |_| }
    end
    n += 100
    now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
  elapsed = now - start
  engine = RUBY_ENGINE == "spinel" ? "native" : (defined?(RubyVM::YJIT) && RubyVM::YJIT.enabled? ? "yjit" : "interp")
  printf("%-18s %-7s %10.0f req/s %7.2f us/req\n", name, engine, n / elapsed, elapsed / n * 1e6)
end

bench("rack", 1.0)
bench("cuba", 1.0)
bench("static_roda", 1.0)
bench("static_roda-meth", 1.0)
bench("static_roda-clr", 1.0)
bench("road", 1.0)
puts "---"
bench("rack", 3.0)
bench("cuba", 3.0)
bench("static_roda", 3.0)
bench("static_roda-meth", 3.0)
bench("static_roda-clr", 3.0)
bench("road", 3.0)
