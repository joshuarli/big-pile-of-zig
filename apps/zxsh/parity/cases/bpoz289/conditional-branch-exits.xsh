proc choose(flag: Bool) -> Int {
  let _ = if flag { return 1 } else { return 2 }
  return 3
}
print ${choose(true)}
print ${choose(false)}
