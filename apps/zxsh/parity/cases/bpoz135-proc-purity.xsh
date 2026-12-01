proc observe(value) [] -> Unit { let _ = value }
pure bad() -> Unit { observe(3) }
