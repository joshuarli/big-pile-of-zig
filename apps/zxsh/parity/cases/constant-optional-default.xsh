const fallback = "outer"
type Config = {name: Str = fallback, values: List[Int] = []}
pure local(fallback: Str) -> Str { const prepared = Config(); prepared.name }
const present: Str? = "ready"
const absent: Str? = null
const present_value = present == "ready"
const present_nonnull = present != null
const absent_null = absent == null
const absent_value = absent != "ready"
type Holder = {value: Str?}
const holder: Holder = {value: "ready"}
assert local("inner") == "outer"
assert present_value and present_nonnull
assert absent_null and absent_value
assert holder.value == "ready"
