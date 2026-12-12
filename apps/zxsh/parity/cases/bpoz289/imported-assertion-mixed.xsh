use assertions as a
proc read() [error] -> Result[Int] { Ok(1) }
proc check(value: Int) [error] {
  return when value == 0
  a.positive(read()?)
}
print (check(1) is Ok(_))
