type Box[T] = {values: List[T] = []}
type Words = Box[Str]
print ${Words().values.len()}
