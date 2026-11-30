require "stringio"
io = StringIO.new("abcdef")
buf = +""
p io.read(4, buf), buf
