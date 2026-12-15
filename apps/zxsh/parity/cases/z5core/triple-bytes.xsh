let a = b"""{"a": 1, "x\\\"y"}"""
print (a.len())
print (a as Str)
let m = b"""
  line1
    line2\t
  """
print (m.len())
print (m as Str)
let c = b"""x\ny"""
print (c.len())
let d = b"""é"""
print (d.len())
print ([b"""p""", b"""q"""].len())
