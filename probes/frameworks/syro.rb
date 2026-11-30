require "stringio"
require "syro"

APP = Syro.new do
  on "hello" do
    on :name do
      get { res.text "Hello, #{inbox[:name]}!" }
    end
  end
end

["/hello/Ada", "/hello/Grace", "/missing"].each do |path|
  status, _headers, body = APP.call("REQUEST_METHOD" => "GET", "PATH_INFO" => path, "SCRIPT_NAME" => "",
    "QUERY_STRING" => "", "rack.input" => StringIO.new)
  puts "#{status} #{body.join}"
end
