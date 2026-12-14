pure f() { var s = null; let x = s ?? 4; s = "a"; x }
print ${f()}
