defer { print "cleanup" }
within 30ms { time.sleep(1s) }
print "late"
