let result: Result[UInt] = try { -1 }
let fallback: UInt = 7
print ${result ?? fallback}
