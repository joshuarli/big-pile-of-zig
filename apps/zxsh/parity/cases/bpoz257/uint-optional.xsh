pure f(n: Int) -> UInt {
  let b: UInt? = 2
  let c: UInt? = n
  (b ?? 0) + (c ?? 0)
}
print (f(5))
let top: UInt? = 7
print (top ?? 0)
let none: UInt? = null
print (none ?? 1)
let n = 4
let v: UInt? = n
print (v ?? 0)
var w: UInt? = 3
w = n
print (w ?? 0)
proc g(k: Int) [] -> UInt {
  var u: UInt? = 3
  u = k
  u ?? 0
}
print (g(2))
let d: List[UInt?] = [1, null]
print (d.len())
