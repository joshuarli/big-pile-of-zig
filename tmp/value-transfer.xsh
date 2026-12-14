proc choose() [] -> Int {
  let value = if true { return 7 } else { 4 }
  value + 1
}
print ${choose()}
var visits = 0
for number in [1, 2, 3] {
  let chosen = if number == 2 { continue } else { number }
  visits += chosen
}
print ${visits}
