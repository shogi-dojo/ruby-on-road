# mustermann/caster.rb and rack-session shape.
require "delegate"
class List < DelegateClass(Array)
  def initialize = super([])
end
l = List.new
l << 1
p l.size
