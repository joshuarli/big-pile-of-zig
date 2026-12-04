type Renderer = pure(value: Int) -> Int
pure wrong(value: Str) -> Int { 1 }
proc factory() -> Result[Renderer] { Ok(wrong) }
