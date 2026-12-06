proc pad(count: Int) [error] -> Result[List[Bytes]] {
  var out: List[Bytes] = []
  for _ in range(count) {
    out += [b""]
  }
  out
}

let outcome = try { pad(9223372036854775807) }
print "caught"
let _ = outcome?
print "unreached"
