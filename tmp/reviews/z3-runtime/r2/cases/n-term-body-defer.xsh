defer { print "cleanup" }
p"ready".write("")?
time.sleep(300ms)
print "after"
