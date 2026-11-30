require "roda"

# Sinatra-style routes on Roda: declare each route at class level.
class HelloApp < Roda
  plugin :class_level_routing
  plugin :default_headers, "content-type" => "text/plain"

  root { "Hello, world!" }
  get("hello", String) { |name| "Hello, #{name}!" }
end
