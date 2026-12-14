enum Color { Red, Green }
pure name(c: Color) -> Str { match c { Red => "r", Green => "g" } }
print ${name(.Green)}
