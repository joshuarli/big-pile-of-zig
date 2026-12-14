pure make(target: Str, options: Record) -> Str { target }

proc build(target: Str) {
let value=make(
target,
{
alpha:1,beta:2,gamma:3,delta:4,epsilon:5,zeta:6},
)
}
