pure first(flag: Bool) -> Int {
  if flag { return 8 } else { 9 }
}
pure second(flag: Bool) -> Int {
  if flag { 8 } else { return 9 }
}
print ${first(true)} ${first(false)} ${second(true)} ${second(false)}
