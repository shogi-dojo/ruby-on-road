# Road::SQLite on both runtimes: the native build calls libsqlite3 through FFI,
# CRuby wraps the sqlite3 gem. The two outputs must be identical.
#
#   ruby probes/road_sqlite.rb build/road_sqlite-ruby.db
#   build/road-road_sqlite build/road_sqlite-native.db
require_relative "../lib/road/sqlite"

path = ARGV.fetch(0, "build/road_sqlite.db")
File.delete(path) if File.exist?(path)
db = Road::SQLite.new(path)
db.exec("PRAGMA journal_mode=WAL")
db.exec("CREATE TABLE notes (id INTEGER PRIMARY KEY, title TEXT NOT NULL, n INTEGER NOT NULL)")

insert = db.prepare("INSERT INTO notes (title, n) VALUES (?, ?)")
db.exec("BEGIN")
["plain", "Привіт, світ", "quote ' and \"", "tab\tand\nnewline", ""].each_with_index do |title, i|
  insert.reset.bind_text(1, title).bind_int(2, (i + 1) * 1_000_000_007)
  insert.step
  puts "insert id=#{db.last_insert_id} changes=#{db.changes}"
end
db.exec("COMMIT")

select = db.prepare("SELECT id, title, n FROM notes WHERE id >= ? ORDER BY id")
select.reset.bind_int(1, 2)
while select.step
  title = select.text(1)
  puts "row #{select.int(0)} #{title.inspect} bytes=#{title.bytesize} #{title.encoding} n=#{select.int(2)}"
end

select.reset.bind_int(1, 99)
puts "past the end: #{select.step}"

count = db.prepare("SELECT count(*), sum(n) FROM notes")
count.reset
count.step
puts "count=#{count.int(0)} sum=#{count.int(1)}"

begin
  db.exec("INSERT INTO missing VALUES (1)")
rescue Road::SQLiteError => e
  puts "exec error: #{e.message}"
end
begin
  db.prepare("SELEC nothing")
rescue Road::SQLiteError => e
  puts "prepare error: #{e.message}"
end
dup = db.prepare("INSERT INTO notes (id, title, n) VALUES (?, ?, ?)")
begin
  dup.reset.bind_int(1, 1).bind_text(2, "again").bind_int(3, 0)
  dup.step
rescue Road::SQLiteError => e
  puts "step error: #{e.message}"
end

# A statement stepped to a row and left there keeps its read snapshot open. Once another
# connection commits, a write on this connection fails with "database is locked"
# (SQLITE_BUSY_SNAPSHOT) whatever the busy timeout, and the WAL cannot be checkpointed.
# Resetting the statement after reading releases the snapshot.
other = Road::SQLite.new(path)
other.exec("PRAGMA busy_timeout=100")
peek = other.prepare("SELECT title FROM notes WHERE id = ?")
write = other.prepare("INSERT INTO notes (title, n) VALUES (?, 0)")
[false, true].each do |release|
  peek.reset.bind_int(1, 1)
  peek.step
  peek.reset if release
  insert.reset.bind_text(1, "from db").bind_int(2, 0)
  insert.step
  begin
    write.reset.bind_text(1, "from other")
    write.step
    puts "write after #{release ? "a reset" : "an open"} read: ok"
  rescue Road::SQLiteError => e
    puts "write after #{release ? "a reset" : "an open"} read: #{e.message}"
  end
end
[peek, write].each(&:close)
other.close

[insert, select, count, dup].each(&:close)
db.close
puts "closed"
