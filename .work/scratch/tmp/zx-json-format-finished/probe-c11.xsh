pure render(v: Bool) -> Str { "normal" }
proc emit(value: Any) { print (codec.encode("json", value)?); Ok() }
cli main(machine = false) [error, io] with { name: "sample" } {
  guard let report = codec.encode("json", 1) else { |problem| exit 2 }
  if machine { emit(true) } else { print render(true) }
}
