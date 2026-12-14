enum Item { Empty, Pair(Int, Str) }
pure g() -> Item { .Pair(2, "b") }
print ${g() == Pair(2, "b")}
