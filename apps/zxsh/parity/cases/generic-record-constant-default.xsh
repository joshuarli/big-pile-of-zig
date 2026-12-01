type Box[T] = {value: T}
type Count = Box[Int]
const defaults = {jobs: 4, title: "default"}
pure jobs(value = defaults.jobs) -> Int { value }
let original = Count(value: jobs())
let changed = {...original, value: jobs(9)}
print ${original.value} ${changed.value}
