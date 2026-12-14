pure f(c: List[Str]) -> Bool { c is ["x", ..] }
print ${f(["x"])} ${f([])} ${f(["y", "x"])}
