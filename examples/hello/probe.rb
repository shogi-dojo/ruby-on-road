require_relative "app"

def request(path)
  status, headers, body = HelloApp.call("REQUEST_METHOD" => "GET", "PATH_INFO" => path, "SCRIPT_NAME" => "")
  "#{status} #{headers["content-type"]} #{body.join}"
end

puts request("/")
puts request("/hello/Ada")
puts request("/hello/Grace")
puts request("/missing")
