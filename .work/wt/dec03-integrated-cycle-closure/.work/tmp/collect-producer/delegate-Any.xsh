pure gather(values) { collect { yield @values } }
pure rejected(value: Any) { gather(value) }
