type Loose = {value:Any,metadata:Map[Any]}
type Strict = {value:Int,metadata:Map[Any]}
pure read(items:List[Strict]) -> Int {items[0].value}
let item:List[Loose] = [{value:1,metadata:{}}]
print ${read(item)}
