type Box = {values: Map[Int, Int] = {[42]: 7, [43]: 8, [42]: 9}}
let box = Box()
assert box.values.get(42)? == 9
assert box.values.get(43)? == 8
