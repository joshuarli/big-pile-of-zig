type Loose = {value:List[Any], metadata:Map[Any]}
type Strict = {value:List[Int]?, metadata:Map[Any]}
pure read(item:Strict) -> Int {0}
let item:Loose = {value:[1],metadata:{}}
print ${read(item)}
