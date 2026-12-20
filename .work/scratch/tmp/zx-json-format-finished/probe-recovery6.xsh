pure filtered(values: List[Str]) -> Result[List[Str]] {
  let picked = try {
    let output = [item for item in values if item != ""]
    output
  }
  picked
}
assert filtered(["ok", ""])? == ["ok"]
