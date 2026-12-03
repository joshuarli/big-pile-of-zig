pure labels(flag: Bool) -> Map[Str?] {
  if flag { {["a"]: "x", ["b"]: null} } else {
    ctx "scope" { {["c"]: "y"} }
  }
}
assert labels(true).len() == 2
assert labels(false).len() == 1
