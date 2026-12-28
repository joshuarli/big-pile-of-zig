##! Module fixture.
## Mutates only its copied map.
export pure update(values: Map[Str,Int]) -> Map[Str,Int] { var copy = values; copy["a"] += 7; copy["z"] = 8; copy }
