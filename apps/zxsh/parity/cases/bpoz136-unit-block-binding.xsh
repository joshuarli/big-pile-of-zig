proc pick(flag: Bool) -> Int {
  let unit = {
    print "block"
    if flag { return 1 }
  }
  2
}
print ${pick(true)}
print ${pick(false)}
