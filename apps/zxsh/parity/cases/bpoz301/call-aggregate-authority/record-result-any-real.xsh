type Loose = {value:Result[Any], metadata:Map[Any]}
type Strict = {value:Result[Int], metadata:Map[Any]}
pure read(item:Strict) -> Int {0}
let item:Loose = {value:Ok(1),metadata:{}}
print ${read(item)}
