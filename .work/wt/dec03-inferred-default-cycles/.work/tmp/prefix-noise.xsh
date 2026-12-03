let prefix = 2 * 3
pure a(value = b()) { value }
pure b(value = c()) { value }
pure c(value = a()) { value }
