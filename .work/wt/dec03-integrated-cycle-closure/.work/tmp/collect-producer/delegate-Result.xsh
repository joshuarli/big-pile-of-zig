pure gather(values) { collect { yield @values } }
pure rejected(value: Result[List[Int]]) { gather(value) }
