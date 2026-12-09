# Native entry: Spinel compiles this file into the board executable, which both
# migrates and serves (docs/deploy-many-apps.md).
#
#   bin/road-build examples/board/bin/server.rb -o build/board/server
#   BOARD_DB=build/board/board.sqlite3 build/board/server migrate
#   BOARD_DB=build/board/board.sqlite3 PORT=8080 WORKERS=1 build/board/server
#
# The same file runs on CRuby: ruby examples/board/bin/server.rb [migrate|serve]
require_relative "../app"
require_relative "../../../lib/road/server"

Board::POSTS.configure(ENV.fetch("BOARD_DB", "board.sqlite3"))
command = ARGV.empty? ? "serve" : ARGV[0]
case command
when "migrate"
  # Creates the schema and seeds an empty database, then exits.
  Board::POSTS.setup(ENV.fetch("BOARD_SEED", "10000").to_i)
  puts "board: migrated #{ENV.fetch("BOARD_DB", "board.sqlite3")}"
when "serve"
  Road::Server.from_env(Board.handler).run
else
  $stderr.puts "usage: server [migrate|serve]"
  exit 2
end
