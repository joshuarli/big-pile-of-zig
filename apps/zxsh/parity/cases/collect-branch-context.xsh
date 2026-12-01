pure choose(flag: Bool) -> List[Int] {
  if flag { collect {} } else { collect { yield 2 } }
}
pure size(xs: List[Int]) -> Int { xs.len() }
let xs: List[Int] = if false { collect {} } else { collect { yield 3 } }
print ${choose(true).len()} ${choose(false)[0]} ${xs[0]}
print ${size(if true { collect {} } else { collect { yield 4 } })}
