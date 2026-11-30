require "sequel"
db = Sequel.sqlite
puts db.fetch("select 42 as value").first[:value]
