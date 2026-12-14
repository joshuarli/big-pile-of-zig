on TERM [io, fs, error] { print (p"deadline".exists()?); exit 42 }
p"ready".write("")?
time.sleep(3s)
print "after"
