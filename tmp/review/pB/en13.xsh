enum Item { Empty, Pair(Int, Str) }
enum Other { Empty, Pair(Int, Str) }
pure f(v: Item) -> Int { match v { Other.Empty => 1, else => 0 } }
print ${f(Item.Empty)}
