type Observation[T] = {state: Str, samples: List[T] = []}
type CountObservation = Observation[Int]
let count = CountObservation(state: "observed", samples: [7])
let wrong: Observation[Str] = count
