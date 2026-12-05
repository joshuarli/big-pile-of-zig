proc always() -> Int {
  guard false else {
    return 1
  }
  2
}

proc never() -> Int {
  guard true else {
    return 1
  }
  2
}

print ${always() + never()}
