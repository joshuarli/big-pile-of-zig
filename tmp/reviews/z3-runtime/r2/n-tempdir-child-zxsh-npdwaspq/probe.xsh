tempdir t {
  let h = spawn run /bin/sh -c "sleep 0.3; touch ${t}/x" ?
  print "body"
}
time.sleep(500ms)
print "after"
