proc label() [io] -> Str { print "label"; "operation" }
pure show() -> Int { ctx label() { 3 } }
print ${show()}
