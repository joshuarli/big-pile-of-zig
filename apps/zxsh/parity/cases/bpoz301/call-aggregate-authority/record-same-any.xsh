type Loose = {value: Int?, metadata: Map[Any]}
type Strict = {value: Int, metadata: Map[Any]}
pure read(item: Strict) -> Int {item.value}
let item: Loose = {value:null, metadata:{}}
print ${read(item)}
