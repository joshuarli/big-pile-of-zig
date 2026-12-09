enum Tok { TOp(Str), TEOF }

pure is_op(t: Tok, name: Str) -> Bool {
  match t {
    TOp(s) => return s == name
    else => return false
  }

  return false
}
