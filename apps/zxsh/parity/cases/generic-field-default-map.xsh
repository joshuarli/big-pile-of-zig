type Store[T] = {values: Map[T] = {}, value: T? = null}
type Numbers = Store[Int]
type Words = Store[Str]
let numbers = Numbers()
let words = Words()
let populated = Numbers(values: {["count"]: 4})
print ${"count" in numbers.values} ${"count" in words.values} ${populated.values.get("count")?}
