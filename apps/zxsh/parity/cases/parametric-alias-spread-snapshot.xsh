type Box[T] = {value: T, items: List[T] = []}
type Count = Box[Int]
var input = {value: 1}
proc change() -> Int { input.value = 9; 2 }
let result = Count(...input, items: [change()])
print $result.value $input.value
