var reads = 0
proc pull() [error] -> Result[Int] {
  reads += 1
  if reads == 3 { fail "done" }
  return Ok(reads)
}
proc main() [io, error] {
  while let Ok(item) = pull() { print $item }
  print $reads
}
