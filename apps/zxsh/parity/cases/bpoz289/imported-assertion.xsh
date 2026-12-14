use assertions as a
proc check(value: Int) [error] {
  return when value == 0
  a.positive(value)
}
print (check(0) is Ok(_))
print (check(1) is Ok(_))
print (check(2) is Err(_))
