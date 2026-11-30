# Control: the hello routes as a bare Rack lambda, no framework.
APP = lambda do |env|
  path = env["PATH_INFO"]
  if path.start_with?("/hello/") && path.length > 7
    [200, {"content-type" => "text/plain"}, ["Hello, #{path[7..]}!"]]
  else
    [404, {"content-type" => "text/plain"}, []]
  end
end

["/hello/Ada", "/hello/Grace", "/missing"].each do |path|
  status, _headers, body = APP.call("REQUEST_METHOD" => "GET", "PATH_INFO" => path, "SCRIPT_NAME" => "")
  puts "#{status} #{body.join}"
end
