require_relative "app"
require "sequel"

database = Sequel.sqlite
database.create_table(:answers) { Integer :id; Integer :value }
database[:answers].insert(id: 1, value: 42)
RoadApp.opts[:database] = database
