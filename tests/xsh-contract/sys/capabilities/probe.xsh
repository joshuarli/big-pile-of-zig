if system.uname()?.sysname == "Linux" {
  let s = linux.privileges()?
  var sorted = true
  for numbers in [s.effective, s.permitted, s.inheritable, s.bounding, s.ambient] {
    var previous = -1
    for number in numbers { if number <= previous { sorted = false }; previous = number }
  }
  var subset = true
  for number in s.effective { if ! (number in s.permitted) { subset = false } }
  var ambient = true
  for number in s.ambient { if ! (number in s.permitted and number in s.inheritable) { ambient = false } }
  print f"sorted={sorted}"
  print f"subset={subset}"
  print f"ambient={ambient}"
  print f"last={s.last_capability >= 0 and s.last_capability < 64}"
} else {
  print "not-run: Linux capabilities"
}
