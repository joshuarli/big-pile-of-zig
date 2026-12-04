type Renderer = pure(value: Int) -> Int
pure defaulted(value: Int = 1) -> Int { value * 2 }
pure renderer() -> Renderer { defaulted }
let selected = renderer()
print selected(value: 3)
