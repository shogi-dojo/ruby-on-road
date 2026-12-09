# Spinoff on both runtimes: the native build and CRuby must print the same lines.
#
#   ruby spinoff/probe.rb build/spinoff-ruby.db
#   $SPINEL_ROOT/bin/spinel --strict-require spinoff/probe.rb -o build/spinoff && build/spinoff build/spinoff-native.db
require_relative "../lib/road/sqlite"
require_relative "lib/spinoff"

path = ARGV.fetch(0, "build/spinoff.db")
File.delete(path) if File.exist?(path)
DB = Spinoff::Database.new(Road::SQLite.new(path))
DB.run("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, price INTEGER, weight REAL, status TEXT)")

def show(label, value) = puts("#{label}: #{value.inspect}")

items = DB[:items]
DB.transaction do
  [["Pen", 120, 0.02, "active"], ["Ink \"blue\"", 450, nil, "active"], ["Pad", nil, 0.3, "gone"],
   ["Book's end", 1999, 1.25, "active"], ["Café ✓", 300, 0.5, nil]].each do |name, price, weight, status|
    show "insert", items.insert(name: name, price: price, weight: weight, status: status)
  end
end

show "all", items.all
show "first by id", items.where(id: 2).first
show "missing", items.where(id: 99).first
show "count", items.count
show "active count", items.where(status: "active").count
show "IN", items.where(id: [1, 3, 5]).select(:id, :name).all
show "IS NULL", items.where(price: nil).select(:name).all
show "exclude", items.exclude(status: "gone").exclude(status: nil).order(Spinoff.desc(:price)).select(:name, :price).all
show "string where", items.where("price > ? AND weight < ?", 200, 1.0).order(:name).select(:name).all
show "limit offset", items.order(:id).limit(2, 1).select(:id).all
show "offset only", items.order(:id).offset(3).select(:id).all
show "get", items.where(id: 4).get(:name)
show "empty?", [items.where(id: 1).empty?, items.where(id: 99).empty?]
show "sql", items.where(name: "Book's end", id: [1, 2]).exclude(price: nil).order(:name, Spinoff.desc(:id)).limit(3).sql
show "select_sql", items.where(status: "active").where("price > ?", 10).select_sql
show "update", items.where(status: "active").update(status: "sold", price: 5)
show "after update", items.where(status: "sold").select(:id, :price).order(:id).all
show "delete", items.where(id: [2, 3]).delete
show "left", items.order(:id).select(:id, :status).all
show "each", (items.select(:id).each { |row| print row["id"], " " }).table
puts
rolled = begin
  DB.transaction do
    items.insert(name: "temp", price: 1, weight: 1.0, status: "x")
    raise ArgumentError, "roll back"
  end
rescue ArgumentError => e
  e.message
end
show "rollback", [rolled, items.count]
show "literal", [Spinoff.literal(nil), Spinoff.literal(true), Spinoff.literal(1.5), Spinoff.literal("it's")]
show "quote", Spinoff.quote("we\"ird")
begin
  items.where("nope = ?", 1).all
rescue Road::SQLiteError => e
  show "error", e.message
end
