enum Token { Word(Str), Call(Str), Op(Str), Number(Int), Pair(Str, Int), Empty }
pure spelling(token: Token) -> Str { match token { Word(word) | Call(word) => word; Op(op) => op; else => "" } }
pure weight(token: Token) -> Int {
  match token {
    Number(n) | Pair(_, n) => n
    Word(text) | Call(text) | Op(text) => text.byte_len()
    Empty => 0
  }
}
let tokens: List[Token] = [.Word("a"), .Call("bc"), .Op("+"), .Number(7), .Pair("x", 3), .Empty]
for token in tokens {
  print "${spelling(token)}|${weight(token)}"
}
