pure first(value: Int = second(5)) { value }
pure second(value: Int = first(6)) { value }
print ${first()} ${second()}

pure anchored(value: Int = inferred()) { value }
pure inferred(value = anchored()) { value }
print ${anchored(3)} ${inferred(4)}
