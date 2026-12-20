pure filtered(values: List[Str]) -> Result[List[Str]] {
  let picked = try {
    let output = [item for item in values if item != ""]
    output
  }
  picked
}
assert filtered(["ok", ""])? == ["ok"]
enum Mode { Single, Double }
pure change(flag: Bool) -> Mode {
  var mode: Mode = .Single
  mode = if flag { .Single } else { .Double }
  mode
}
assert change(false) == .Double
pure key(name: Str, file: Str?, job: Str?) -> Result[Str] {
  json.encode([name, file, job])
}
assert key("v", null, "foo")? == "[\"v\",null,\"foo\"]"
pure parts(name: Str, opt: Str?) -> List[Str?] {
  let values = [name, opt]
  values
}
assert parts("a", null)[1] == null
