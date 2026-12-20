proc emit(value: Any) -> Result[Unit] { print (codec.encode("json", value)?); Ok() }
cli main(machine = false) [error, io] with { name: "sample" } {
  if machine { emit(true) } else { print "normal" }
}
