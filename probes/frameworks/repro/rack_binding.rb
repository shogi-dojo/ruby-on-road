# rack/builder.rb:6 shape: binding as an object.
TOPLEVEL = ->(obj) { obj.instance_eval { binding } }
p TOPLEVEL.call(Object.new).class
