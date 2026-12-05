let result = within 5s {
  defer { print "cleanup" }
  let _ = run.bytes sh -c "trap 'echo int > marker; exit 7' INT; kill -INT \$PPID; i=0; while [ \$i -lt 500000 ]; do i=\$((i+1)); done"
  42
}
print (result is Err(_))
