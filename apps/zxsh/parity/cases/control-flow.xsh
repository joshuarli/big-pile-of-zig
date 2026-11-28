var i = 0
var odd = 0
while true {
  i += 1
  if i > 9 {
    break
  }
  if i % 2 == 0 {
    continue
  }
  odd += i
}
print "odd sum" $odd
for arg in args {
  if arg == "skip" {
    continue
  } else if arg == "stop" {
    break
  } else {
    print "arg" $arg
  }
}
let grade = if odd > 20 { "high" } else { "low" }
print $grade
proc check(v: Int) {
  guard v >= 0 else {
    eprint "negative" $v
    exit 4
  }
  print "ok" $v
}
check(1)
check(-1)
print "unreachable"
