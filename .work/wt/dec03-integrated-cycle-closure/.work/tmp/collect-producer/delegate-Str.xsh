pure gather(values) { collect { yield @values } }
pure rejected(value: Str) { gather(value) }
