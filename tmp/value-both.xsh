proc choose(flag: Bool) [] -> Int {
  let value = if flag { return 4 } else { return 7 }
  value + 1
}
print ${choose(true)}
