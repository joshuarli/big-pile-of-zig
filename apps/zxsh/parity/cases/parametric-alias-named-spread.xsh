type Box[T] = {value: T, items: List[T] = []}
type Count = Box[Int]
proc traced(n: Int) [io] -> Int { print $n; n }
let result = Count(items: [traced(1)], ...{value: traced(2)})
let input = {value: 5}
let other = Count(...input)
print $result.value ${result.items[0]} $other.value
