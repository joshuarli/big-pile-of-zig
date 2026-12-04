pure f(w: List[Str]) -> Bool { var p = null; for s in w { if p != null and s <= (p ?? s) { return false }; p = s }; true }
print ${f(["a","b"])} ${f(["b","a"])}
