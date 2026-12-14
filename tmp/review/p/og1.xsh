error E = Missing(code: Int)
pure bad() -> Result[Int, E] { Err(.Missing(code: 7)) }
let r = try {
  let v = bad()?
  v + 1
}
print "mid"
let w = r?
print w
