pure f(x) -> Int { 1 }
pure g(x) -> Int { f(x) }
print ${g("s")}
