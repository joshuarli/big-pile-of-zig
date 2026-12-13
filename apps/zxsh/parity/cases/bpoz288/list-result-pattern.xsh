let values: List[Result[Int]] = ["bad".parse_int(), "no".parse_int()]
if let [Err(left), Err(right)] = values {
  print ${left.message} ${right.message}
}
let mixed = ["3".parse_int(), "bad".parse_int()]
if let [Ok(number), Err(_)] = mixed {
  print $number
}
if let [Err(_), Ok(number)] = mixed {
  print $number
} else {
  print "no match"
}
