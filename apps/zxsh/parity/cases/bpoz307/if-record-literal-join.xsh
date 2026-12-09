type Out = {output: Bytes, invalid: Str?, warnings: List[Str]}
proc render(x: Int) [error] -> Out { {output: b"r", invalid: if x > 1 { "bad" } else { null }, warnings: []} }
proc main(...argv: List[Str]) [error] -> Int {
  for item in argv {
    let selected = if item != "x" { render(item.byte_len()) } else {
      {output: b"lit", invalid: null, warnings: []}
    }
    print (selected.invalid ?? "none")
    print (selected.warnings.len())
    print (selected.output.len())
  }
  0
}
