pure f(x) -> Int { 1 }
pure g(x) -> Int { f(x) + 1 }
print ${g("s")}
