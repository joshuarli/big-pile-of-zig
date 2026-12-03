pure gather(values) { collect { yield @values } }
pure rejected(value: Bytes) { gather(value) }
