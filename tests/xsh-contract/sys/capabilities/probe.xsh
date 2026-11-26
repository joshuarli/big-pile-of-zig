let marker = "not-run: Linux-only observation normalized"
if system.uname()?.sysname == "Linux" {
  let s = linux.privileges()?
  assert s.last_capability >= 0 and s.last_capability < 64
  var sorted = true
  for numbers in [s.effective, s.permitted, s.inheritable, s.bounding, s.ambient] {
    var previous = -1
    for number in numbers { if number <= previous { sorted = false }; previous = number }
  }
  assert sorted
  print $marker
} else {
  print $marker
}
