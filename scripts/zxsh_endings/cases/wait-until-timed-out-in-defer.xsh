# 3 [defer|error]
errdefer { print "error" }
if args.len() == 0 {
  defer {
    print "defer"
    wait until false within 200ms every 20ms
    print "never"
  }
}
print "never"
