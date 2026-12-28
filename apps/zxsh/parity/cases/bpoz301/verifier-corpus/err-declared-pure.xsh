pure recovered() -> Str { Err(error.failure("x")) ?? "ready" }
print ${recovered()}
