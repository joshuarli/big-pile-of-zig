##! A repository tool.

## Check a repository.
##
## More detail.
cli main repo check(name: Str, count: Int = 2) {
  print f"check {name} {count}"
}
## Synchronize a repository.
cli main repo sync_all() {
  print "sync"
}
