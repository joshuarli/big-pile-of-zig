proc main() {
  defer { print "cleanup" }
  run sh -c "(sleep 0.2; kill -INT \$PPID) &"
  while true {
  }
  print "unreachable"
}
main()
