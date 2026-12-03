proc work() [error] -> Result[Str] { defer { error.fail("cleanup") }; "value" }
print ${work() ?? "fallback"}
