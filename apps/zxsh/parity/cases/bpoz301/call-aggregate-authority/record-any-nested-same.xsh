type Loose = {value: {x:Int?, metadata: Map[Any]}}
type Strict = {value: {x:Int, metadata: Map[Any]}}
pure read(item: Strict) -> Int {item.value.x}
let item: Loose = {value:{x:null, metadata:{}}}
print ${read(item)}
