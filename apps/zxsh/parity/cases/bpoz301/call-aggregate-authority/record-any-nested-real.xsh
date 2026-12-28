type Loose = {value: {x:Any, metadata: Map[Any]}}
type Strict = {value: {x:Int, metadata: Map[Any]}}
pure read(item: Strict) -> Int {item.value.x}
let item: Loose = {value:{x:1, metadata:{}}}
print ${read(item)}
