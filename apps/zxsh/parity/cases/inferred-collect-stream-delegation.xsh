pure gather(values) { collect { yield @values } }
pure rejected(value: Stream[Int]) { gather(value) }
