# Road::SQLite: a small SQLite adapter with one API on both runtimes.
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
# (INTEGER, FLOAT, TEXT, BLOB or NULL below), then st.int, st.float or st.text;
# bind_float and bind_null bind the other value kinds.
#
# Reset a statement once you have read what you need (or step it until it returns
# false). A statement left on a row holds a read snapshot: in WAL mode the log cannot
# be checkpointed past it and keeps growing, and once another connection writes, a
# write on this connection fails with "database is locked" whatever the busy timeout.
#
# Native builds call libsqlite3 through Spinel's FFI and a C fragment, so a row
# costs its column Strings and nothing else. The sqlite3 package goes through
# Spinel's emulated C API instead: every value crossing it is a handle that each
# garbage collection walks, and its fork-safety Mutex links the threaded runtime
# (docs/server-poc.md). CRuby wraps the sqlite3 gem.
#
# A failing call raises Road::SQLiteError with SQLite's message.
class Road
  class SQLiteError < StandardError
  end

  class SQLite
    # Column types, as sqlite3_column_type numbers them.
    INTEGER = 1
    FLOAT = 2
    TEXT = 3
    BLOB = 4
    NULL = 5
  end
end

if RUBY_ENGINE == "spinel"
  module RoadSQL
    ffi_lib "sqlite3"
    ffi_source <<~C
      #include <sqlite3.h>
      /* Handles cross into Ruby as integers: 0 is "none". */
      long road_db_open(const char *path) {
        sqlite3 *db = NULL;
        int rc = sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, NULL);
        if (rc != SQLITE_OK) { sqlite3_close(db); return 0; }
        return (long)(intptr_t)db;
      }
      int road_db_exec(long db, const char *sql) { return sqlite3_exec((sqlite3 *)(intptr_t)db, sql, NULL, NULL, NULL); }
      const char *road_db_errmsg(long db) { return db ? sqlite3_errmsg((sqlite3 *)(intptr_t)db) : "cannot open database"; }
      long road_db_last_id(long db) { return (long)sqlite3_last_insert_rowid((sqlite3 *)(intptr_t)db); }
      int road_db_changes(long db) { return sqlite3_changes((sqlite3 *)(intptr_t)db); }
      int road_db_close(long db) { return sqlite3_close_v2((sqlite3 *)(intptr_t)db); }
      long road_st_prepare(long db, const char *sql) {
        sqlite3_stmt *st = NULL;
        if (sqlite3_prepare_v3((sqlite3 *)(intptr_t)db, sql, -1, SQLITE_PREPARE_PERSISTENT, &st, NULL) != SQLITE_OK) return 0;
        return (long)(intptr_t)st;
      }
      int road_st_reset(long st) {
        sqlite3_stmt *s = (sqlite3_stmt *)(intptr_t)st;
        sqlite3_clear_bindings(s);
        return sqlite3_reset(s);
      }
      int road_st_bind_int(long st, int i, long v) { return sqlite3_bind_int64((sqlite3_stmt *)(intptr_t)st, i, (sqlite3_int64)v); }
      int road_st_bind_text(long st, int i, const char *s, long len) {
        return sqlite3_bind_text((sqlite3_stmt *)(intptr_t)st, i, s, (int)len, SQLITE_TRANSIENT);
      }
      /* 1 row ready, 0 done, -1 error (the database's errmsg says why). */
      int road_st_step(long st) {
        int rc = sqlite3_step((sqlite3_stmt *)(intptr_t)st);
        return rc == SQLITE_ROW ? 1 : rc == SQLITE_DONE ? 0 : -1;
      }
      long road_st_int(long st, int i) { return (long)sqlite3_column_int64((sqlite3_stmt *)(intptr_t)st, i); }
      const char *road_st_text(long st, int i) {
        sqlite3_stmt *s = (sqlite3_stmt *)(intptr_t)st;
        const unsigned char *t = sqlite3_column_text(s, i);
        sp_ffi_bin_len = sqlite3_column_bytes(s, i);
        return t ? (const char *)t : "";
      }
      double road_st_float(long st, int i) { return sqlite3_column_double((sqlite3_stmt *)(intptr_t)st, i); }
      int road_st_type(long st, int i) { return sqlite3_column_type((sqlite3_stmt *)(intptr_t)st, i); }
      int road_st_count(long st) { return sqlite3_column_count((sqlite3_stmt *)(intptr_t)st); }
      const char *road_st_name(long st, int i) {
        const char *n = sqlite3_column_name((sqlite3_stmt *)(intptr_t)st, i);
        return n ? n : "";
      }
      int road_st_bind_float(long st, int i, double v) { return sqlite3_bind_double((sqlite3_stmt *)(intptr_t)st, i, v); }
      int road_st_bind_null(long st, int i) { return sqlite3_bind_null((sqlite3_stmt *)(intptr_t)st, i); }
      int road_st_finalize(long st) { return sqlite3_finalize((sqlite3_stmt *)(intptr_t)st); }
    C
    ffi_func :road_db_open, [:str], :long
    ffi_func :road_db_exec, [:long, :str], :int
    ffi_func :road_db_errmsg, [:long], :str
    ffi_func :road_db_last_id, [:long], :long
    ffi_func :road_db_changes, [:long], :int
    ffi_func :road_db_close, [:long], :int
    ffi_func :road_st_prepare, [:long, :str], :long
    ffi_func :road_st_reset, [:long], :int
    ffi_func :road_st_bind_int, [:long, :int, :long], :int
    ffi_func :road_st_bind_text, [:long, :int, :binstr, :long], :int
    ffi_func :road_st_step, [:long], :int
    ffi_func :road_st_int, [:long, :int], :long
    ffi_func :road_st_text, [:long, :int], :binstr
    ffi_func :road_st_float, [:long, :int], :double
    ffi_func :road_st_type, [:long, :int], :int
    ffi_func :road_st_count, [:long], :int
    ffi_func :road_st_name, [:long, :int], :str
    ffi_func :road_st_bind_float, [:long, :int, :double], :int
    ffi_func :road_st_bind_null, [:long, :int], :int
    ffi_func :road_st_finalize, [:long], :int
  end

  class Road
    class SQLite
      class Statement
        def initialize(db, st)
          @db = db
          @st = st
        end

        def reset
          RoadSQL.road_st_reset(@st)
          self
        end

        def bind_int(i, value)
          RoadSQL.road_st_bind_int(@st, i, value)
          self
        end

        def bind_text(i, value)
          RoadSQL.road_st_bind_text(@st, i, value, value.bytesize)
          self
        end

        def bind_float(i, value)
          RoadSQL.road_st_bind_float(@st, i, value)
          self
        end

        def bind_null(i)
          RoadSQL.road_st_bind_null(@st, i)
          self
        end

        def column_count = RoadSQL.road_st_count(@st)
        def column_name(i) = RoadSQL.road_st_name(@st, i)
        def column_type(i) = RoadSQL.road_st_type(@st, i)
        def float(i) = RoadSQL.road_st_float(@st, i)

        def step
          rc = RoadSQL.road_st_step(@st)
          raise Road::SQLiteError, RoadSQL.road_db_errmsg(@db) if rc < 0
          rc == 1
        end

        def int(i)
          RoadSQL.road_st_int(@st, i)
        end

        def text(i)
          RoadSQL.road_st_text(@st, i).force_encoding(Encoding::UTF_8)
        end

        def close
          RoadSQL.road_st_finalize(@st)
          @st = 0
        end
      end

      def initialize(path)
        @db = RoadSQL.road_db_open(path)
        raise Road::SQLiteError, "cannot open #{path}" if @db == 0
      end

      def exec(sql)
        raise Road::SQLiteError, RoadSQL.road_db_errmsg(@db) if RoadSQL.road_db_exec(@db, sql) != 0
        self
      end

      def prepare(sql)
        st = RoadSQL.road_st_prepare(@db, sql)
        raise Road::SQLiteError, RoadSQL.road_db_errmsg(@db) if st == 0
        Statement.new(@db, st)
      end

      def last_insert_id
        RoadSQL.road_db_last_id(@db)
      end

      def changes
        RoadSQL.road_db_changes(@db)
      end

      def close
        RoadSQL.road_db_close(@db)
        @db = 0
      end
    end
  end
else
  require "sqlite3"

  class Road
    class SQLite
      # SQLite's own message: the gem appends the SQL text on further lines.
      def self.message(error)
        error.message.lines.first.to_s.chomp.delete_suffix(":")
      end

      class Statement
        def initialize(st)
          @st = st
          @row = nil
        end

        def reset
          @st.reset!
          @st.clear_bindings!
          @row = nil
          self
        end

        def bind_int(i, value)
          @st.bind_param(i, value)
          self
        end

        def bind_text(i, value)
          @st.bind_param(i, value)
          self
        end

        def bind_float(i, value)
          @st.bind_param(i, value)
          self
        end

        def bind_null(i)
          @st.bind_param(i, nil)
          self
        end

        def column_count = @st.columns.size
        def column_name(i) = @st.columns[i]

        # The type of the value in the current row, as SQLite reports it.
        def column_type(i)
          case @row[i]
          when Integer then INTEGER
          when Float then FLOAT
          when nil then NULL
          else @row[i].encoding == Encoding::BINARY ? BLOB : TEXT
          end
        end

        def float(i)
          @row[i].to_f
        end

        def step
          @row = @st.step
          !@row.nil?
        rescue SQLite3::Exception => e
          raise Road::SQLiteError, SQLite.message(e)
        end

        def int(i)
          @row[i].to_i
        end

        def text(i)
          v = @row[i]
          v.nil? ? "" : v.to_s
        end

        def close
          @st.close
        end
      end

      def initialize(path)
        @db = SQLite3::Database.new(path)
      rescue SQLite3::Exception => e
        raise Road::SQLiteError, SQLite.message(e)
      end

      def exec(sql)
        @db.execute_batch(sql)
        self
      rescue SQLite3::Exception => e
        raise Road::SQLiteError, SQLite.message(e)
      end

      def prepare(sql)
        Statement.new(@db.prepare(sql))
      rescue SQLite3::Exception => e
        raise Road::SQLiteError, SQLite.message(e)
      end

      def last_insert_id
        @db.last_insert_row_id
      end

      def changes
        @db.changes
      end

      def close
        @db.close
      end
    end
  end
end
