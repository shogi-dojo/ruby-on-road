require "sqlite3"
db = SQLite3::Database.new(":memory:")
puts db.get_first_value("select 42")
db.close
