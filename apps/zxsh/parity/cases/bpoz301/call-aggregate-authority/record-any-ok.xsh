type Row = {value:Int,metadata:Map[Any]}
pure read(item:Row) -> Int {item.value}
let item:Row = {value:1,metadata:{}}
print ${read(item)}
