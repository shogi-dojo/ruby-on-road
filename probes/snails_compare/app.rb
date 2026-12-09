# The snails-benchmark scenario in Road: GET /up and GET /items/:id over the same
# SQLite table, answering the same JSON bytes as the snails app.
require "json"
require_relative "../../lib/road"
require_relative "../../lib/road/sqlite"

class Items
  def initialize(path)
    @path = path
    @db = nil
    @find = nil
    @pid = 0
  end

  # One row as JSON text, or nil. Built from a Hash, as snails' render(json:) does.
  def find_json(id)
    connection
    st = @find.reset.bind_int(1, id)
    out = nil
    if st.step
      out = JSON.generate({"id" => st.int(0), "name" => st.text(1), "description" => st.text(2),
                           "price" => st.int(3), "status" => st.text(4)})
    end
    st.reset
    out
  end

  private

  def connection
    return @db if @db && @pid == Process.pid
    db = Road::SQLite.new(@path)
    db.exec("PRAGMA journal_mode=WAL")
    db.exec("PRAGMA busy_timeout=5000")
    @find = db.prepare("SELECT id, name, description, price, status FROM items WHERE id = ?")
    @db = db
    @pid = Process.pid
    db
  end
end

class ItemsApp < Road
  ITEMS = Items.new(ENV.fetch("DATABASE_PATH", "items.sqlite3"))

  get "/up" do |_req, res|
    res.json "{\"status\":\"ok\"}"
  end

  get "/items/:id" do |_req, res, id|
    body = ITEMS.find_json(id.to_i)
    if body
      res.json body
    else
      res.status = 404
      res.json ""
    end
  end
end
