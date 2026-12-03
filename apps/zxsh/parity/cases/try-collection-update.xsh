var out: List[Str] = []
let result: Result[List[Str]] = try {
  out += ["before"]
  out += [if true { [f"{item}" for item in [true, false]].join(",") } else { "no" }]
  out
}
assert result? == ["before", "true,false"]
assert out == ["before", "true,false"]
