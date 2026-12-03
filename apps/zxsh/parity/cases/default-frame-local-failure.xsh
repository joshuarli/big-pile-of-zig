pure choose(value = { let zero = 0; let x = 1 / zero; x }) -> Int { value }
pure caller() -> Int { let n = 3; n + choose() }
print ${caller()}
