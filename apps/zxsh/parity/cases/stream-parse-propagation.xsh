stream values(s: Str) -> Stream[Int] { defer { print "cleanup" }; let parsed = s.parse_int()?; yield parsed }
proc read(s: Str) [io, error] -> Result[Int] {
  var total = 0
  for n in values(s) { total += n }
  Ok(total)
}
print ${read("8")?}
let failed: Result[Int] = try { read("bad")? }
print (failed is Err(_))
