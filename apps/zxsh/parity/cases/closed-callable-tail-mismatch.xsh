type Renderer = pure(value: Int) -> Int
pure wrong(item: Int) -> Int { 1 }
pure renderer() -> Renderer { wrong }
