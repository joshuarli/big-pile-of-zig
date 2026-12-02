proc main(target: RelPath? = null) {
  if target != null { print target.display() } else { print "absent" }
}
