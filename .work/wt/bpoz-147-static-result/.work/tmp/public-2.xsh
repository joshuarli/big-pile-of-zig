type Alias = Result[Str, Error]
pure f() -> Alias { Ok("s") }
print ${f()?}
