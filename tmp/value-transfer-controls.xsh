proc choose(flag: Bool) [io] -> Int {
  let value = if flag { defer { print "return cleanup" }; return 7 } else { 4 }
  value + 1
}
print ${choose(true)}
print ${choose(false)}
var visits = 0
for number in [1, 2, 3, 4] {
  let chosen = if number == 2 { defer { print "continue cleanup" }; continue } else { number }
  let other = if number == 4 { 1 } else { chosen }
  visits += other
}
print ${visits}
