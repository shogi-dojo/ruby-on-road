module Maker
  def self.new(*input)
    input = input.first if input.size < 2
    case input
    when Array then input.map { |i| new(i) }
    else "made #{input}"
    end
  end
end
p Maker.new("a")
p Maker.new(["b", "c"])
