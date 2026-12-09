# Native entry: Spinel compiles this file into the board executable.
#
#   $SPINEL_ROOT/bin/spinel --strict-require examples/board/bin/server.rb -o build/board/server
#   BOARD_DB=build/board/board.sqlite3 PORT=8080 WORKERS=1 build/board/server
#
# The same file runs on CRuby: ruby examples/board/bin/server.rb
require_relative "../app"
require_relative "../../../lib/road/server"

Board::POSTS.configure(ENV.fetch("BOARD_DB", "board.sqlite3"))
Board::POSTS.setup(ENV.fetch("BOARD_SEED", "10000").to_i)
Road::Server.from_env(Board.handler).run
