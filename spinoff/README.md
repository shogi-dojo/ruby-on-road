# Spinoff

Sequel's dataset API, cut down to Ruby that [Spinel](https://github.com/matz/spinel)
compiles. The same code runs on CRuby and as a native binary. Why it exists, and why
it is not a Sequel port: [docs/sequel-on-spinel.md](../docs/sequel-on-spinel.md).

```ruby
require_relative "../lib/road/sqlite"   # the connection
require_relative "spinoff/lib/spinoff"

DB = Spinoff::Database.new(Road::SQLite.new("app.sqlite3"))
items = DB[:items]

id = items.insert(name: "Pen", price: 120)
items.where(id: id).first                     # {"id" => 1, "name" => "Pen", "price" => 120}
items.where(status: "active").exclude(price: nil)
     .order(:name, Spinoff.desc(:price)).limit(10).all
items.where("price > ?", 100).count
items.where(id: [1, 2]).update(status: "sold") # rows changed
items.where(id: 2).delete
items.where(id: 2).sql                         # SELECT * FROM "items" WHERE ("id" = 2)
DB.transaction { items.insert(name: "Pad") }
```

- Datasets are immutable; each call returns a new one.
- Values are always bound through `?` placeholders; `sql` writes them in only for reading.
- Statements are prepared once per SQL text and reused.
- Rows are Hashes keyed by column name (Strings), with Integer, Float, String or nil values.
- The connection is any object with `Road::SQLite`'s interface, so Spinoff has no
  dependency of its own.

Parity probe: `spinoff/probe.rb`, run by `bin/probe`.
