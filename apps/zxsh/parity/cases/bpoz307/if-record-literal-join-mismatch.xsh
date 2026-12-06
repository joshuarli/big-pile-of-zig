type Out = {output: Bytes, invalid: Str?}
pure render(x: Int) -> Out { {output: b"r", invalid: null} }
let n = 1
let selected = if n > 0 { render(n) } else { {output: b"lit", invalid: 3} }
print (selected.output.len())
