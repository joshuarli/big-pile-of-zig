proc descend(depth: Int) [error] {
  return when depth == 0
  descend(depth - 1)
  return Err(error.failure("stopped")) when depth == 2
  print "unwound $depth"
}
for depth in [1, 3] {
  if let Err(failure) = descend(depth) { print "failed $depth" } else { print "completed $depth" }
}
descend(3)
print "after"
