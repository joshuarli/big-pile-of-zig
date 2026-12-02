pure inner(text: Str) -> Int {
  text.byte_len()
}

pure outer(text: Str) -> Int {
  text.byte_len()
}

let n = 1
let total = outer(inner(n))
print $total
