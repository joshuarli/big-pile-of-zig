pure a(value = b()) { value }
pure extra(n: Int = 3) -> Int { n + 1 }
pure b(value = c()) { value }
pure c(value = a()) { value }
print ${extra()}
