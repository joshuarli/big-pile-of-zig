pure add_when_present(value, flag) -> Int { if flag != null { value + 1 } else { 0 } }
print "before"
let _ = add_when_present("bad", "present")
