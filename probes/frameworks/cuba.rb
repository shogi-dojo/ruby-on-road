require "stringio"
require "cuba"

Cuba.define do
  on get, "hello/:name" do |name|
    res.write "Hello, #{name}!"
  end
end

["/hello/Ada", "/hello/Grace", "/missing"].each do |path|
  status, _headers, body = Cuba.call("REQUEST_METHOD" => "GET", "PATH_INFO" => path, "SCRIPT_NAME" => "",
    "QUERY_STRING" => "", "rack.input" => StringIO.new)
  puts "#{status} #{body.join}"
end
