type Callback = pure(value: Int) -> Int
pure good(value: Int) -> Int { value }
pure bad(value: Str) -> Int { 0 }
let callbacks: List[Callback] = [good, bad]
print ${callbacks[0](1)}
