type Loose = {value: Str, metadata: Map[Any]}
type Strict = {value: Int, metadata: Map[Any]}
pure read(item: Strict) -> Int {item.value}
let item: Loose = {value:"x", metadata:{}}
print ${read(item)}
