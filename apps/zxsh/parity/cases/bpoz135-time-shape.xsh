proc clock() [time] -> Int { time.now() }
let value = clock()
assert value > 0
print "clock observed"
