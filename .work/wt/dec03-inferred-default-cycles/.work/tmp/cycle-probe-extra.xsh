pure a(value = (b() + 1)) { value }
pure b(value = c()) { value }
pure c(value = a()) { value }
