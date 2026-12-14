pure f(a, b) { a + b }
pure g(x, y) { f(x, y) }
print ${g(1, 2)} ${g("a", "b")}
