# Native-build shadow of sqlite3-ruby's fork_safety.rb, found first through
# `spinel -I examples/board/spinel`. CRuby never loads it.
#
# The original tracks connections in a WeakRef list behind a Mutex, so a forked child
# can close inherited writable connections. Any Mutex makes Spinel link its threaded
# runtime (about 12% slower per request on the event loop). The board never shares a
# connection across fork (Posts#setup closes before Road::Server forks, and each
# worker opens its own), so tracking is not needed.
module SQLite3
  module ForkSafety
    def self.hook!
    end

    def self.track(_database)
    end

    def self.discard
    end

    def self.suppress_warnings!
    end
  end
end
