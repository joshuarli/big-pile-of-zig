pure f() { var s = null; let x = s ?? 4; let u: UInt? = s; x }
print ${f()}
