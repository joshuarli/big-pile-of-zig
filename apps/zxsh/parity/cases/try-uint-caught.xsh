let result: Result[UInt] = try { assert false, "missing"; -1 }
let fallback: UInt = 7
print ${result ?? fallback}
