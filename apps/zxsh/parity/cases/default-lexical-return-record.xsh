type Box = {value: Str}
proc choose(value = if true { defer { print "cleanup" }; return Box(value: "owned") } else { 4 }) [io] -> Box { Box(value: "body") }
let result = choose()
print ${result.value}
