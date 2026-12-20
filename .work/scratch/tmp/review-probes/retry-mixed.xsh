var attempts = 0
proc tick() -> Result[Int] { attempts += 1; attempts }
let result = retry [0ms, 0ms] {
  assert tick()? == 3
  let _ = attempts
}
match result { Ok(_) => print "done"; Err(_) => print "unexpected" }
print $attempts
