##! model
use dep as d
## box
export type Box[T] = {value: T, owner: d.Inner}
