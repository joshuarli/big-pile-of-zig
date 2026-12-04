proc f() -> Int { var v = []; if 1 in v { return 1 }; v += ["a"]; v.len() }
print ${f()}
