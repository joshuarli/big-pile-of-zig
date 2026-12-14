pure f(value, flag) -> Int { if flag != null { value + 1 } else { 0 } }
print "before"
print ${f("x", null)}
