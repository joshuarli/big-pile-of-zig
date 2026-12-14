on TERM [io, fs, error] { print (p"deadline".exists()?); exit 42 }
on INT [io, fs, error] { print (p"deadline".exists()?); exit 43 }
defer { print "cleanup" }
p"ready".write("")?
time.sleep(2s)
