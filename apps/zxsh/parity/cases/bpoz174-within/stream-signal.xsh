let result = within 4s {
  defer { print "cleanup" }
  let rows = run.stream --text sh -c "trap 'touch signaled; exit 7' TERM; sleep 0.1; kill -TERM \$PPID; i=0; while [ \$i -lt 500000 ]; do i=\$((i+1)); done; touch late; echo row" ?
  var n = 0
  for row in rows { n += 1 }
  n
}
print (result is Err(_))
