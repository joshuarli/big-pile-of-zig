proc main(target: RelPath? = null) {
  if target != null { print target.display() } else { print "absent" }
}
if args.len() < 2 { main(@args)? }
