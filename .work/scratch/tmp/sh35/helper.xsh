pure accept(value: Int) -> Int { value }

export pure relay(value: Int) -> Int { accept(value:) }
