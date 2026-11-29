let nums = [1, 2]
let mixed: List[Union[Int, Str]] = [@nums, "x"]
let first = mixed[0]
if first is Int { print ${first} }
