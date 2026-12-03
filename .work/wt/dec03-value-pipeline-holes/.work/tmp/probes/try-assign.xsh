let captured: Result[List[Str]] = try {
  var out: List[Str] = []
  out += ["ok"]
  out
}
assert captured? == ["ok"]
