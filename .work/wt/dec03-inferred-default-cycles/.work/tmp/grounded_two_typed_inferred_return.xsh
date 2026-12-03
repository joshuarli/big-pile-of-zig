pure a(value: Int = b(1)) { value }
pure b(value: Int = a(2)) { value }
print ${a()} ${b()}
