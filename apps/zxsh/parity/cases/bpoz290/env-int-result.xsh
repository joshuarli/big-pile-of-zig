env ({BPOZ_INTEGER: "42", BPOZ_MALFORMED: "x"}) {
  let value = env.int("BPOZ_INTEGER")
  let invalid = env.int("BPOZ_MALFORMED")
  print ${value?} ${invalid is Err(_)}
}
