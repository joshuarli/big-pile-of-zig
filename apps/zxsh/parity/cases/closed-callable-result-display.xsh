type Renderer = pure(value: Int) -> Int
pure double(value: Int) -> Int { value * 2 }
proc factory() -> Result[Renderer] { Ok(double) }
let r = factory()
print $r
