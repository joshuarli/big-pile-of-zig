pure wrong_key(flag: Bool) -> Map[Str?] {
  if flag { {["a"]: null} } else { ctx "scope" { {[7]: "x"} } }
}
pure wrong_value(flag: Bool) -> Map[Str?] {
  if flag { {["a"]: null} } else { ctx "scope" { {["x"]: true} } }
}
