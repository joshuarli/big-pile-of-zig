type Envelope[T] = {value: T}
type IntEnvelope = Envelope[Int]
pure explicit(box = IntEnvelope(value: 4)) -> Int { box.value }
pure inferred(box = Envelope(value: 5)) -> Int { box.value }
print ${explicit()} ${inferred()}
