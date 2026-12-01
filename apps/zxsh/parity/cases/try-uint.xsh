let result: Result[UInt] = try { 3 }
let fallback: UInt = 7
print ${result ?? fallback}
