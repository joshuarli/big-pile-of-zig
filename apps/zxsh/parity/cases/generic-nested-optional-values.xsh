type Box[T] = {value: T?}
let a: Box[Int?] = {value: 3}
let b: Box[Int?] = {value: null}
let boxes: List[Box[Int?]] = [a, b]
for x in boxes {
  let v = x.value ?? 10
  print ${v ?? 20}
}
let c: Box[Str?] = Box(value: "hi")
let w = c.value ?? "none"
print ${w ?? "inner"}
print ${a == b}
print ${a.value == b.value}
var d: Box[Int?] = {value: null}
d.value = 8
print ${(d.value ?? 0) ?? 1}
d.value = null
print ${(d.value ?? 0) ?? 1}
