proc emit(value: Any) { print (codec.encode("json", value)?); Ok() }
cli main(machine = false) [error, io] with { name: "sample" } {
  emit(1)
  if machine { emit(true) } else { print "normal" }
}
