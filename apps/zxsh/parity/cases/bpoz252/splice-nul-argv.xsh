let bad = ["ok", "a\u{0}b"]
print "before"
run printf "%s\n" @bad
