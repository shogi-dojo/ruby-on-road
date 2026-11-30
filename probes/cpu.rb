def checksum(seed)
  value = seed
  8_000_000.times { value = (value * 31 + 7) % 1_000_003 }
  value
end

a = Thread.new { checksum(1) }
b = Thread.new { checksum(2) }
c = Thread.new { checksum(3) }
d = Thread.new { checksum(4) }
puts a.value + b.value + c.value + d.value
