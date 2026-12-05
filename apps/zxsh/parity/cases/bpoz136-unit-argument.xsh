pure unit() -> Unit {}
pure take(value: Unit) -> Int { 1 }
pure identity(value) { value }
pure maybe(flag, value) { if flag { value } else { null } }
let u = unit()
print ${take(u)} ${take(unit())}
let same = identity(u)
let kept = maybe(true, unit())
let dropped = maybe(false, u)
let a = same == unit()
let b = kept == u
let c = dropped == null
print $a $b $c
