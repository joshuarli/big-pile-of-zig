type Loose = {value:Map[Any], metadata:Map[Any]}
type Strict = {value:Union[Map[Int], Str], metadata:Map[Any]}
pure read(item:Strict) -> Int {0}
let item:Loose = {value:{a:1},metadata:{}}
print ${read(item)}
