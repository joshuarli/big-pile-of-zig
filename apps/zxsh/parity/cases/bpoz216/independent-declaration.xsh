pure convert(n: Int) -> Int { n }
pure broken(value) { convert("a") }
proc invoke(value, action: Proc) { let observed = action.call(); value }
