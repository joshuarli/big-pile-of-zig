pure choose(flag: Bool, value) { return Err("bad") when flag; value }
print "before"
let _ = choose(false, 7)
