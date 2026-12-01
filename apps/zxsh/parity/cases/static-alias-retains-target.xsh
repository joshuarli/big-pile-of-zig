proc choose(value = 3) -> Int { value }
let alias = choose
let choose = 42
print ${alias()}
