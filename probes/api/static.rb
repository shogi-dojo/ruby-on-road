# Static files: static "/assets", root serves regular files under root, never outside it.
require_relative "../../lib/road"
require_relative "support"

class StaticApp < Road
  static "/assets", "probes/static/public"
  static "/nocache", "probes/static/public/", cache_control: nil

  get "/assets/dynamic" do
    text "a fixed route under the prefix beats the static *file route"
  end
end

def fetch(method, target)
  raw = StaticApp.serve(method, target, "", "", "", +"")
  sep = raw.index("\r\n\r\n")
  head = raw[0, sep].split("\r\n")
  keep = head[1..].select { |l| l.start_with?("content-type:", "content-length:", "cache-control:") }
  body = raw.byteslice(sep + 4, raw.bytesize - sep - 4)
  shown = body.bytes.any? { |b| b > 127 || (b < 32 && b != 10) } ? "#{body.bytesize} bytes, starts #{body.byteslice(0, 8).unpack1("H*")}" : body.inspect
  puts "#{method} #{target}: #{head[0]} [#{keep.join(" | ")}] #{shown}"
end

fetch "GET", "/assets/app.css"
fetch "GET", "/assets/notes.txt"
fetch "GET", "/assets/img/dot.png"
fetch "HEAD", "/assets/app.css"
fetch "GET", "/assets/data.bin"
fetch "GET", "/nocache/app.css"
fetch "GET", "/assets/dynamic"
fetch "GET", "/assets/missing.css"
fetch "GET", "/assets/img"
fetch "GET", "/assets/.env"
fetch "GET", "/assets/../app.css"
fetch "GET", "/assets/img/../app.css"
fetch "GET", "/assets/./app.css"
fetch "GET", "/assets//app.css"
fetch "GET", "/assets/..%2fapp.css"
fetch "POST", "/assets/app.css"
puts "safe: #{Road.safe_path?("a/b.css")} #{Road.safe_path?("../x")} #{Road.safe_path?("a\\b")} #{Road.safe_path?("")} #{Road.safe_path?("a/.git/x")}"
