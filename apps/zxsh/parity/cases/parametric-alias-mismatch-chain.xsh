type Observation[T] = {state: Str, samples: List[T] = []}
type Number = Int
type CountObservation = Observation[Number]
type Later = CountObservation
let original = Later(state: "observed", samples: [7])
let copy = original
let wrong: Observation[Str] = copy
