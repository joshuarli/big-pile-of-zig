proc emit(value: Any) { print (codec.encode("json", value)?); Ok() }
cli main(machine = false) [error, io] with { name: "sample" } {
  if machine { emit(true) } else { print "normal" }
}
proc emit(value: Any) { print (codec.encode("json", value)?); Ok() }
cli main discover(machine = false) [error, io] with { name: "sample discover" } {
  if machine { emit(true) } else { print "normal" }
}
