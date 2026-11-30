# The hello app on each router. APPS[name] is a Rack app answering
# GET /hello/:name with "Hello, NAME!" (text/plain) and 404 otherwise.
require "rack"
require "roda"
require "cuba"
require_relative "../frameworks/static_roda/lib/static_roda"
require_relative "../frameworks/static_roda/lib/static_roda/plugins/default_headers"
require_relative "../frameworks/static_roda/lib/static_roda/plugins/class_level_routing"
require_relative "../road/lib/road"

APPS = {}

APPS["rack"] = lambda do |env|
  path = env["PATH_INFO"]
  if path.start_with?("/hello/") && path.length > 7
    [200, {"content-type" => "text/plain"}, ["Hello, #{path[7..]}!"]]
  else
    [404, {"content-type" => "text/plain"}, []]
  end
end

class RodaTree < Roda
  plugin :default_headers, "content-type" => "text/plain"
  route do |r|
    r.get("hello", String) { |name| "Hello, #{name}!" }
  end
end
APPS["roda"] = RodaTree.freeze.app

class RodaClassLevel < Roda
  plugin :class_level_routing
  plugin :default_headers, "content-type" => "text/plain"
  get("hello", String) { |name| "Hello, #{name}!" }
end
APPS["roda-class-level"] = RodaClassLevel.freeze.app

class CubaHello < Cuba
  define do
    on get, "hello/:name" do |name|
      res.write "Hello, #{name}!"
    end
  end
end
APPS["cuba"] = CubaHello

class StaticRodaTree < StaticRoda
  extend StaticRoda::Plugins::DefaultHeaders::ClassMethods
  include StaticRoda::Plugins::DefaultHeaders::InstanceMethods

  default_headers "content-type" => "text/plain"

  route do |r|
    r.get("hello", String) { |name| "Hello, #{name}!" }
  end
end
APPS["static_roda"] = StaticRodaTree

class StaticRodaClassLevel < StaticRoda
  extend StaticRoda::Plugins::DefaultHeaders::ClassMethods
  include StaticRoda::Plugins::DefaultHeaders::InstanceMethods
  extend StaticRoda::Plugins::ClassLevelRouting::ClassMethods
  include StaticRoda::Plugins::ClassLevelRouting::InstanceMethods

  default_headers "content-type" => "text/plain"

  get("hello", String) { |name| "Hello, #{name}!" }
end
APPS["static_roda-clr"] = StaticRodaClassLevel

class RoadHello < Road
  get "/hello/:name" do |_req, res, name|
    res.text "Hello, #{name}!"
  end
end
APPS["road"] = RoadHello
