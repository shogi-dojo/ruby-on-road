require "sqlite3"
require "json"
require_relative "../records/post"

# Queries for posts. One SQLite connection per process: Road::Server forks its workers
# after boot, so the connection opens lazily on the first query in each process.
class Posts
  SCHEMA = <<~SQL
    CREATE TABLE IF NOT EXISTS posts (
      id INTEGER PRIMARY KEY,
      title TEXT NOT NULL,
      body TEXT NOT NULL,
      created_at INTEGER NOT NULL
    )
  SQL

  def initialize
    @path = ""
    @fixed_now = 0
    @db = nil
    @pid = 0
    @find = nil
    @latest = nil
    @insert = nil
  end

  # fixed_now > 0 pins created_at (the probe needs stable output).
  def configure(path, fixed_now = 0)
    @path = path
    @fixed_now = fixed_now
    self
  end

  # Creates the table and seeds count posts into an empty database, then closes the
  # connection so forked workers start without one. Run once at boot, before forking.
  def setup(count)
    db = connection
    db.execute(SCHEMA)
    if db.get_first_value("SELECT count(*) FROM posts").to_i == 0 && count > 0
      insert = db.prepare("INSERT INTO posts (title, body, created_at) VALUES (?, ?, ?)")
      db.transaction do
        i = 1
        while i <= count
          insert.execute("Post #{i}", "Seeded body #{i}. " * 4, 1_700_000_000 + i)
          i += 1
        end
      end
      insert.close
    end
    close
  end

  def latest(limit)
    connection
    list = []
    @latest.execute(limit).each { |r| list << Post.new(r[0].to_i, r[1].to_s, r[2].to_s, r[3].to_i) }
    list
  end

  def find(id)
    connection
    r = @find.execute(id).next
    return nil if r.nil?
    Post.new(r[0].to_i, r[1].to_s, r[2].to_s, r[3].to_i)
  end

  def create(title, body)
    db = connection
    @insert.execute(title, body, @fixed_now > 0 ? @fixed_now : Time.now.to_i)
    db.last_insert_row_id
  end

  def count
    connection.get_first_value("SELECT count(*) FROM posts").to_i
  end

  def close
    return if @db.nil?
    @find&.close
    @latest&.close
    @insert&.close
    @db.close
    @db = nil
    @find = nil
    @latest = nil
    @insert = nil
  end

  private

  def connection
    db = @db
    return db if db && @pid == Process.pid
    db = SQLite3::Database.new(@path)
    db.execute("PRAGMA journal_mode=WAL")
    db.execute("PRAGMA synchronous=NORMAL")
    db.execute("PRAGMA busy_timeout=2000")
    db.execute(SCHEMA)
    @find = db.prepare("SELECT id, title, body, created_at FROM posts WHERE id = ?")
    @latest = db.prepare("SELECT id, title, body, created_at FROM posts ORDER BY id DESC LIMIT ?")
    @insert = db.prepare("INSERT INTO posts (title, body, created_at) VALUES (?, ?, ?)")
    @db = db
    @pid = Process.pid
    db
  end
end
