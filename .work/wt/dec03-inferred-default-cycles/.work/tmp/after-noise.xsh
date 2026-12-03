pure a(value = b()) { value }
pure b(value = c()) { value }
pure c(value = a()) { value }
print ${a(3)} ${b(4)}
