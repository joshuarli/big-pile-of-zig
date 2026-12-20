type Defaulted = proc(root: Path = p".") -> Result[Unit]
type Rest = proc(...roots: List[Path]) -> Result[Unit]
type Twice = pure(n: Int, n: Int) -> Int
type Untyped = pure(n = 1) -> Int
type Member = Union[pure(n: Int) -> Int, Str]

print "unreachable"
