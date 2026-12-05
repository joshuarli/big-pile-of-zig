enum Token {
  Operator(Str),
  End
}

pure name(token: Token) -> Str {
  let selected = if let Operator(op) = token { op } else { "(end)" }
  selected
}

pure required(token: Token) -> Str {
  let selected = if let Operator(op) = token { op } else { return "(missing)" }
  selected + "!"
}

print name(Operator("+"))
print name(End)
print required(Operator("*"))
print required(End)
