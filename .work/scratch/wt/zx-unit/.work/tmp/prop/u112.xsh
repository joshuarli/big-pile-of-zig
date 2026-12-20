pure f(r: Result[Bool]) -> Int { if r { return 1 }; 0 }
assert f(Ok(true)) == 1
