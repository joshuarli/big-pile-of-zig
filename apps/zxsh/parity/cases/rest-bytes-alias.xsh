type Arguments = List[Bytes]
proc main(...argv: Arguments) {
  let count = args.len()
  print $count
}
