proc fallback() [io] -> Int { print "default"; 1 }
proc compute(item: Int) [io] -> Int { print "body"; item * 10 + 2 }
proc render(value = fallback()) {
  defer { print "cleanup" }
  compute(value)
}
print ${render(value: 7)?}
print ${render()?}
