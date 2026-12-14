error F = A(message: Int) | B(message: Int)
error G = Only(message: Int)
pure read(value: F) -> Str { value.message }
pure single(value: G) -> Str { value.message }
print read(F.B(message: 5))
print single(G.Only(message: 3))
