##! A record template.
use dependency as dep
## A value and its owner.
export type Box[T] = {value: T, owner: dep.Owner}
