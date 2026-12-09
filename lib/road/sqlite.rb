# Road::SQLite is Spinoff's SQLite connection (vendor/spinoff/lib/spinoff/sqlite.rb),
# one API on both runtimes: FFI to libsqlite3 natively, the sqlite3 gem on CRuby.
#
#   db = Road::SQLite.new("app.sqlite3")
#   db.exec("PRAGMA journal_mode=WAL")           # statements without rows
#   st = db.prepare("SELECT id, title FROM posts WHERE id = ?")
#   st.reset
#   st.bind_int(1, 42)                           # bind_text(i, str) for text
#   while st.step                                # true while a row is ready
#     st.int(0); st.text(1)                      # typed column reads
#   end
#   db.last_insert_id; db.changes; st.close; db.close
#
# For rows of unknown shape: st.column_count, st.column_name(i) and st.column_type(i)
# (Road::SQLite::INTEGER, FLOAT, TEXT, BLOB or NULL), then st.int, st.float or st.text.
# Reset a statement once you have read what you need: one left on a row holds a WAL
# read snapshot. Spinoff's README covers the details. A failing call raises
# Road::SQLiteError (Spinoff::SQLiteError) with SQLite's message.
#
# For Sequel-style queries on the same connection, require "spinoff" from the same
# vendored checkout and use Spinoff::Database.
require_relative "../../vendor/spinoff/lib/spinoff/sqlite"

class Road
  SQLite = Spinoff::SQLite
  SQLiteError = Spinoff::SQLiteError
end
