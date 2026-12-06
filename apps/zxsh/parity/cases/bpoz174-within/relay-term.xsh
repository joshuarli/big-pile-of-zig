let result = within 5s {
  defer { print "cleanup" }
  run sh -c "trap 'echo term > marker; exit 7' TERM; kill -TERM \$PPID; i=0; while [ \$i -lt 500000 ]; do i=\$((i+1)); done"
  42
}
print (result is Err(_))
