pure gather(values) { collect { yield @values } }
pure rejected(value: Map[Str, Int]) { gather(value) }
