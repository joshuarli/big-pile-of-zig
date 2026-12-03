proc choose(flag: Bool) -> List[Int] {
  return if flag { collect {} } else { collect { yield 9 } }
}
var xs: List[Int] = [1]
xs = if true { collect {} } else { collect { yield 3 } }
print ${xs.len()} ${choose(false)[0]}
