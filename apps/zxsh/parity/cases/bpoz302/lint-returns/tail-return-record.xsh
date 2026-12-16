type Row = {value: Int}
pure row(code: Int) -> Row {
  match code {
    0 => return {value: 1}
    else => return {value: 2}
  }
}
