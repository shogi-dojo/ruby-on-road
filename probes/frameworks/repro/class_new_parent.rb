# roda.rb:286 shape: per-subclass anonymous request classes.
class Request; def hi = "hi from #{self.class.superclass}"; end
class App
  def self.inherited(sub)
    super
    sub.const_set(:Req, Class.new(Request))
  end
end
class Mine < App; end
p Mine::Req.new.hi
