proc choose(flag: Bool) [] -> Int {
  let value = if flag { 4 } else { return 7 }
  value + 1
}
print ${choose(true)}
print ${choose(false)}
var visits = 0
for number in [1, 2, 3] {
  let chosen = if number == 3 { break } else { number }
  visits += chosen
}
print ${visits}
