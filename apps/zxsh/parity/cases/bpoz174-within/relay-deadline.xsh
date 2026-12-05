let result = within 100ms {
  defer { print "cleanup" }
  run sh -c "trap '' TERM; kill -TERM \$PPID; sleep 2"
  42
}
print (result is Err(_))
