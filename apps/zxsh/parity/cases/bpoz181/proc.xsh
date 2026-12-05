proc count() -> Result[Int] {
  let rows = run.stream --text sh -c "echo a; echo b; exit 2"
  var n = 0
  for row in rows { n = n + 1 }
  return Ok(n)
}
let n = count()?
print "$n"
