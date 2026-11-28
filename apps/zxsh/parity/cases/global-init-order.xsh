# Functions called after the top-level bindings they name are initialized
# read and write them.
let later = "now"
var count = 1
maybe(true)
bump()
bump()
print $count
proc maybe(flag: Bool) {
  if flag {
    print $later
  }
  print "maybe done"
}
proc bump() {
  count += 1
}
