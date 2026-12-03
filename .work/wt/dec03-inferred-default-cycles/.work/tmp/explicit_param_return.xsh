pure a(value: Int = b()) -> Int { value }
pure b(value = a()) -> Int { value }
print ${a(3)} ${b(4)}
