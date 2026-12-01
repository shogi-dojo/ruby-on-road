# Readiness pollers for Road::Server. Both answer the same three calls:
#
#   poller.add(io)            # watch io for readability
#   poller.delete(io)         # stop watching (call before io.close)
#   poller.wait(seconds)      # => Array of readable IOs, empty on timeout
#
# Native builds use EventPoller: epoll on Linux, kqueue on macOS and the BSDs,
# through a small C fragment compiled into the binary. Registration is paid once
# per connection and a wake costs O(ready sockets). CRuby uses SelectPoller,
# IO.select over every watched socket, which costs O(open sockets) per wake: fine
# for development, and the reason the native path does not use it (docs/server-poc.md).
class Road
  class SelectPoller
    def initialize
      @ios = []
    end

    def add(io)
      @ios << io
    end

    def delete(io)
      @ios.delete(io)
    end

    def wait(timeout)
      ready = IO.select(@ios, nil, nil, timeout)
      ready.nil? ? [] : ready[0]
    end
  end
end

if RUBY_ENGINE == "spinel"
  module RoadPoll
    ffi_source <<~C
      #include <errno.h>
      #include <time.h>
      #define ROAD_POLL_MAX 512
      #ifdef __linux__
      #include <sys/epoll.h>
      static struct epoll_event road_poll_events[ROAD_POLL_MAX];
      int road_poll_open(void) { return epoll_create1(EPOLL_CLOEXEC); }
      /* exclusive: wake one of the processes sharing a listener, not all of them. */
      int road_poll_add(int set, int fd, int exclusive) {
        struct epoll_event e;
        e.events = EPOLLIN | (exclusive ? EPOLLEXCLUSIVE : 0);
        e.data.u64 = 0;
        e.data.fd = fd;
        return epoll_ctl(set, EPOLL_CTL_ADD, fd, &e);
      }
      int road_poll_del(int set, int fd) { return epoll_ctl(set, EPOLL_CTL_DEL, fd, NULL); }
      /* Returns the number of ready fds; 0 on timeout or a signal, so traps run. */
      int road_poll_wait(int set, int ms) {
        int n = epoll_wait(set, road_poll_events, ROAD_POLL_MAX, ms);
        return n < 0 ? 0 : n;
      }
      int road_poll_fd(int i) { return road_poll_events[i].data.fd; }
      #else
      #include <sys/event.h>
      static struct kevent road_poll_events[ROAD_POLL_MAX];
      int road_poll_open(void) { return kqueue(); }
      int road_poll_add(int set, int fd, int exclusive) {
        struct kevent k;
        (void)exclusive;
        EV_SET(&k, fd, EVFILT_READ, EV_ADD, 0, 0, NULL);
        return kevent(set, &k, 1, NULL, 0, NULL);
      }
      int road_poll_del(int set, int fd) {
        struct kevent k;
        EV_SET(&k, fd, EVFILT_READ, EV_DELETE, 0, 0, NULL);
        return kevent(set, &k, 1, NULL, 0, NULL);
      }
      int road_poll_wait(int set, int ms) {
        struct timespec ts;
        ts.tv_sec = ms / 1000;
        ts.tv_nsec = (long)(ms % 1000) * 1000000L;
        int n = kevent(set, NULL, 0, road_poll_events, ROAD_POLL_MAX, &ts);
        return n < 0 ? 0 : n;
      }
      int road_poll_fd(int i) { return (int)road_poll_events[i].ident; }
      #endif
    C
    ffi_func :road_poll_open, [], :int
    ffi_func :road_poll_add, [:int, :int, :int], :int
    ffi_func :road_poll_del, [:int, :int], :int
    ffi_func :road_poll_wait, [:int, :int], :int
    ffi_func :road_poll_fd, [:int], :int
  end

  class Road
    class EventPoller
      def initialize
        @set = RoadPoll.road_poll_open
        @ios = {}
        @ready = []
        @first = true
      end

      # The first io added is the listener, shared by every worker process.
      def add(io)
        fd = io.fileno
        @ios[fd] = io
        RoadPoll.road_poll_add(@set, fd, @first ? 1 : 0)
        @first = false
      end

      def delete(io)
        fd = io.fileno
        @ios.delete(fd)
        RoadPoll.road_poll_del(@set, fd)
      end

      def wait(timeout)
        n = RoadPoll.road_poll_wait(@set, (timeout * 1000).to_i)
        @ready.clear
        i = 0
        while i < n
          io = @ios[RoadPoll.road_poll_fd(i)]
          @ready << io if io
          i += 1
        end
        @ready
      end
    end
  end
end
