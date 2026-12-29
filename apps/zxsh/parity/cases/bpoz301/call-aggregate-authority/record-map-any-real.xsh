type Loose = {value: Int, metadata: Map[Any]}
type Strict = {value: Int, metadata: Map[Int]}
pure read(item: Strict) -> Int {item.value}
let item: Loose = {value:1, metadata:{}}
print ${read(item)}
