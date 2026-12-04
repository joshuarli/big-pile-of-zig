proc key(value: Str) [io] -> Str { print f"key {value}"; return value }
proc value(amount: Int) [io] -> Int { print f"value {amount}"; return amount }
proc spread() [io] -> Map[Int] { print "spread"; return {["same"]: 3} }
let values = {[key("same")]: value(1), same: value(2), ...spread(), [key("last")]: value(4)}
print (values.get("same") ?? 0) (values.get("last") ?? 0)
