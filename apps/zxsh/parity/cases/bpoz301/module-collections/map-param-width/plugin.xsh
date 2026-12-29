##! Module fixture.
type Narrow = {name: Str}
## Contract method.
export pure get(row: Map[Str,Narrow]) -> Str { row["a"].name }
