proc emit() { print (codec.encode("json", true)?); Ok() }
cli main(machine = false) [error, io] with { name: "sample" } {
  if machine { emit() } else { print "normal" }
}
