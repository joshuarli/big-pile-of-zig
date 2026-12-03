pure a(value = b()) { 7 }
pure b(value = a()) { value }
print ${a(3)} ${b(4)}
