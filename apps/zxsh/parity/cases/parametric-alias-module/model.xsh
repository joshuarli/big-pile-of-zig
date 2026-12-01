##! Generic alias using a private declaration.
type Local = {name: Str}
## A record with a private dependency.
export type Box[T] = {value: T, owner: Local}
## The alias is specialized in this module's scope.
export type Alias[T] = Box[List[T]]
## A concrete public constructor.
export type Counts = Alias[Int]
