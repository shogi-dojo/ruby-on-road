# SQLite and JSON paths the board PoC needs, on CRuby and Spinel native.
#
#   ruby probes/sqlite_app.rb DB_PATH
#
# On Spinel 300660eb1 the output matches CRuby. The bundled sqlite3 package defers five
# refusals to run time (create_aggregate define_method, load_extension), on paths not used here.
require "sqlite3"
require "json"

path = ARGV[0] || "build/sqlite_app.db"
File.delete(path) if File.exist?(path)
db = SQLite3::Database.new(path)
puts "journal=#{db.get_first_value("PRAGMA journal_mode=WAL")}"
db.execute("PRAGMA synchronous=NORMAL")
db.execute("CREATE TABLE posts (id INTEGER PRIMARY KEY, title TEXT NOT NULL, body TEXT NOT NULL, created_at INTEGER NOT NULL)")

insert = db.prepare("INSERT INTO posts (title, body, created_at) VALUES (?, ?, ?)")
db.transaction do
  i = 1
  while i <= 100
    insert.execute("Post #{i}", "Body <b>#{i}</b> \"quoted\"", 1_700_000_000 + i)
    i += 1
  end
end
insert.close
puts "count=#{db.get_first_value("SELECT count(*) FROM posts")}"

db.execute("INSERT INTO posts (title, body, created_at) VALUES (?, ?, ?)", ["Ünïcode ✓", "line1\nline2", 1_800_000_000])
puts "last_id=#{db.last_insert_row_id}"

find = db.prepare("SELECT id, title, body, created_at FROM posts WHERE id = ?")
row = find.execute(101).next
puts "row=#{row[0]}|#{row[1]}|#{row[2].inspect}|#{row[3]}"
find.reset!
missing = find.execute(9999).next
puts "missing=#{missing.inspect}"
find.close

latest = db.prepare("SELECT id, title FROM posts ORDER BY id DESC LIMIT ?")
ids = []
latest.execute(3).each { |r| ids << "#{r[0]}:#{r[1]}" }
puts "latest=#{ids.join(",")}"
latest.close

post = {"id" => row[0], "title" => row[1], "body" => row[2], "created_at" => row[3]}
puts "json=#{JSON.generate(post)}"
db.close
