proc key(number: Int) [io] -> Str { print f"key:{number}"; "same" }
proc value(number: Int) [io] -> Int { print f"value:{number}"; number }
let result = {[key(number)]: value(number) for number in [1, 2]}
assert result.get("same")? == 2
