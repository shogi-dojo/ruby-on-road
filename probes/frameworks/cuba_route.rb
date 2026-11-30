# Cuba with routes in a method instead of a stored block (the shape Spinel compiles).
require "stringio"
require "cuba"

class HelloApp < Cuba
  def route
    on get, "hello/:name" do |name|
      res.write "Hello, #{name}!"
    end
  end
end

["/hello/Ada", "/hello/Grace", "/missing"].each do |path|
  status, _headers, body = HelloApp.call("REQUEST_METHOD" => "GET", "PATH_INFO" => path, "SCRIPT_NAME" => "",
    "QUERY_STRING" => "", "rack.input" => StringIO.new)
  puts "#{status} #{body.join}"
end
