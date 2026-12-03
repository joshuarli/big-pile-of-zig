pure choose(value = { let x = 7; x }) -> Int { value }
pure caller() -> Int { let y = 3; choose() + y }
print ${caller()}
