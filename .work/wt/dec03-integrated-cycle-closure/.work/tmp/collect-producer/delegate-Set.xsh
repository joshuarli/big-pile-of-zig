pure gather(values) { collect { yield @values } }
pure rejected(value: Set[Int]) { gather(value) }
