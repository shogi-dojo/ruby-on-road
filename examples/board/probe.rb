# Board requests through Board.serve, no socket. CRuby and native output must match:
#
#   ruby examples/board/probe.rb > build/board/probe-ruby.txt
#   $SPINEL_ROOT/bin/spinel --strict-require examples/board/probe.rb -o build/board/probe
#   build/board/probe | diff build/board/probe-ruby.txt -
require_relative "app"

DB = "build/board/probe.sqlite3"
File.delete(DB) if File.exist?(DB)
File.delete(DB + "-wal") if File.exist?(DB + "-wal")
File.delete(DB + "-shm") if File.exist?(DB + "-shm")
Board::POSTS.configure(DB, 1_800_000_000)
Board::POSTS.setup(25)

FORM = "Content-Type: application/x-www-form-urlencoded"

def show(label, method, target, head = "", body = "")
  q = target.index("?")
  path = q ? target[0, q] : target
  query = q ? target[q + 1, target.length - q - 1] : ""
  raw = Board.serve(method, path, query, head, body, +"")
  sep = raw.index("\r\n\r\n")
  lines = raw[0, sep].split("\r\n")
  keep = lines[1, lines.length - 1].select { |l| l.start_with?("content-type:") || l.start_with?("location:") || l.start_with?("allow:") }
  puts "== #{label}: #{lines[0]} #{keep.join(" ")}"
  puts raw[sep + 4, raw.bytesize - sep - 4]
end

puts "count=#{Board::POSTS.count}"
show "health", "GET", "/health"
show "index", "GET", "/"
show "show", "GET", "/posts/3"
show "show missing", "GET", "/posts/999"
show "show non-numeric", "GET", "/posts/abc"
show "api", "GET", "/api/posts/3"
show "api missing", "GET", "/api/posts/999"
show "create", "POST", "/posts", FORM, "title=%3Cscript%3Ealert(1)%3C%2Fscript%3E&body=Caf%C3%A9+%26+%22tea%22+%E2%9C%93"
show "created page", "GET", "/posts/26"
show "created api", "GET", "/api/posts/26"
show "create empty title", "POST", "/posts", FORM, "title=++&body=x"
show "create no body", "POST", "/posts", FORM, ""
show "wrong method", "DELETE", "/posts/3"
show "unknown", "GET", "/nope"
puts "count=#{Board::POSTS.count}"
