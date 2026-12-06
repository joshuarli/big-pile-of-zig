proc f() -> Int {
  let n = "x".parse_int() ?? { |_|
    return "s"
  }
  n
}
print ${f()}
