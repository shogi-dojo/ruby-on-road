require_relative "lib/spinoff"

Gem::Specification.new do |s|
  s.name = "spinoff"
  s.version = Spinoff::VERSION
  s.summary = "Sequel's dataset API for SQLite, in Ruby that Spinel compiles"
  s.description = "Immutable, chainable datasets (where, exclude, select, order, limit, insert, " \
                  "update, delete) over prepared statements. No metaprogramming, so the same code " \
                  "runs on CRuby and as a Spinel native binary."
  s.authors = ["Road contributors"]
  s.license = "MIT"
  s.files = ["lib/spinoff.rb", "README.md"]
  s.required_ruby_version = ">= 3.3"
end
