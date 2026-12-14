pure branch(flag: Bool) -> Int { if flag { return 8 } else { 9 } }
pure chain(n: Int) -> Int { if n == 1 { 8 } else if n == 2 { return 7 } else { return 9 } }
print ${branch(true)} ${branch(false)} ${chain(1)} ${chain(2)} ${chain(3)}
