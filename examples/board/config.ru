# CRuby entry on any Rack server, e.g.
#   BOARD_DB=$PWD/build/board/board.sqlite3 bundle exec iodine -w 1 -t 1 -b 127.0.0.1 -p 8081 examples/board/config.ru
# Iodine may change the working directory, so pass BOARD_DB as an absolute path.
require_relative "app"

Board::POSTS.configure(ENV.fetch("BOARD_DB", File.expand_path("board.sqlite3", __dir__)))
Board::POSTS.setup(ENV.fetch("BOARD_SEED", "10000").to_i)
run Board
