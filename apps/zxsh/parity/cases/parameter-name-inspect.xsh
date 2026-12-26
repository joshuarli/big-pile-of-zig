print f"{syntax.inspect("proc broken(\n", false).diagnostics.len()}"
print f"{syntax.inspect("pure f(a, 1) { a }\n", false).diagnostics.len()}"
