pure keyed(values: Map[UInt, Str], key: Int, marker) { let _ = values.get(key); marker }
let values: Map[UInt, Str] = {[1]: "one"}
let payload: Result[Int, Str] = Err("payload")
let result = keyed(values, -1, payload)
print "executed"
