type Table[K, V] = {entries: Map[K, V]}
type Pair[T] = {left: T, right: T, items: List[T] = []}
type Keyed[K] = {key: K, entries: Map[K, Int]}
let numbers = Table(entries: {[1]: "one", [2]: "two"})
let strings = Table(entries: {one: 1, two: 2})
let nested: Table[Int, Str] = Table(entries: {})
let keyed = Keyed(key: "x", entries: {y: 2})
let spread = Pair(...{left: 3}, right: 4)
print ${numbers.entries[1].upper()} ${strings.entries["one"] + strings.entries["two"]} ${nested.entries.len()}
print $keyed.key ${keyed.entries["y"]} ${spread.left + spread.right} ${spread.items.len()}
