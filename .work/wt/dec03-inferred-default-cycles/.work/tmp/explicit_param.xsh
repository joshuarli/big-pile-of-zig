pure a(value: Int = b()) { value }
pure b(value = a()) { value }
print ${a(3)} ${b(4)}
