##! Module fixture.
type Row = {name: Str, nums: Set[Int]}
## Contract method.
export pure echo(values: Map[Str,List[Row]]) -> Map[Str,List[Row]] { values }
