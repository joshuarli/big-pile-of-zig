type Input = {items: NonEmpty[Int]}
type Output = {items: List[Int]}
pure clear(input) -> Output { {...input, items: []} }
let input: Input = {items: [1]}
assert clear(input).items.len() == 0
