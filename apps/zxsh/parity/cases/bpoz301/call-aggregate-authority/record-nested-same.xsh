type LooseInner = {x:Int?,metadata:Map[Any]}
type StrictInner = {x:Int,metadata:Map[Any]}
type Loose = {value:LooseInner}
type Strict = {value:StrictInner}
pure read(item:Strict) -> Int {item.value.x}
let item:Loose = {value:{x:null,metadata:{}}}
print ${read(item)}
