let h = spawn run /bin/sh -c "sleep 0.6; touch late" ?
p"ready".write("")?
time.sleep(2s)
print "after"
