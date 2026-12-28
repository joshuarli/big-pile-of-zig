let a = Err(error.failure("x")) ?? ["fallback", "tail"]
print ${a.join("+")}
