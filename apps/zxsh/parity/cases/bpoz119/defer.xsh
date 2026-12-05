proc main() {
  defer { print "cleanup" }
  run sh -c "kill -TERM \$PPID; while :; do :; done"
  print "unreachable"
}
main()
