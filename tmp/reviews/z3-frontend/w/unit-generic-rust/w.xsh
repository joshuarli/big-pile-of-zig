pure unit() -> Unit {}
pure maybe(flag: Bool) { if flag { unit() } else { null } }
pure box(value) { [value] }
pure identity(value) { value }
pure choose(flag, value) { if flag { value } else { null } }
let present = maybe(true)
let absent = maybe(false)
let boxed = box(unit())
let same = identity(unit())
let chosen = choose(true, unit())
let skipped = choose(false, unit())
print "${present == unit()} ${absent == null} ${boxed == [unit(), unit()]} ${boxed.len()} ${same == unit()} ${chosen == unit()} ${skipped == null}"
