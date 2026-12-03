error Again = again(message: Str)
pure attempt(n: Int) -> Result[Int, Again] {
  if n < 2 { return Err(Again.again(message: "later")) }
  Ok(n)
}

proc delay(label: Str) [io] -> Duration {
  print $label
  0ms
}

var count = 0
let result = retry [delay("one"), delay("two")] {
  count += 1
  let number = count
  defer { print ${number} }
  attempt(number)?
}
print (result ?? 0)
