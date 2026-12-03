pure choose(value = if true { let x = 7; x } else { let y = 2; y }) -> Int { value }
pure caller() -> Int { let z = 3; choose() + z }
print ${caller()}
