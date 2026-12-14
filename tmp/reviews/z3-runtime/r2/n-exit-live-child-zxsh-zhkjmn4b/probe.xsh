let h = spawn run /bin/sh -c "sleep 0.3; touch late" ?
defer { print "deferred" }
exit 3
