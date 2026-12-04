use left
use right
type Callback = pure(value: Int) -> Int
let callbacks: List[Callback] = [left.add, right.add]
let chosen = 1
print ${callbacks[0](3)} ${callbacks[chosen](3)}
type Fallible = pure(value: Int) -> Result[Int]
pure result(value: Int) -> Result[Int] { Ok(value + 3) }
let fallible: List[Fallible] = [result]
print ${fallible[0](4)?}
