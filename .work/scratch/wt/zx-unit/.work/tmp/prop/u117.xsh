pure f(r: Result[Int, Str]) -> Int { r? }
print ${f(Err("oops"))}
