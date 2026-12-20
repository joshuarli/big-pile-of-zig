##! Second.
type Row = {fresh: Int}
## Concrete result.
export pure make(n: Int) -> Row { {fresh: n} }
