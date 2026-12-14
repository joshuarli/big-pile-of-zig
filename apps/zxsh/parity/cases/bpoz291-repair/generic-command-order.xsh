proc mark(label: Str, value: Str) [io] -> Str {
  print $label
  return value
}
proc invoke(payload) {
  run.capture --text XSH_GENERIC_ORDER=${mark("env", "ready")} ${mark("target", "sh")} -c "printf ignored" "quoted-${mark("quoted", "word")}" > ${mark("redirect", "/dev/null")} ${mark("tail", "after")}
  return payload
}
assert invoke(7)? == 7
assert invoke("word")? == "word"
