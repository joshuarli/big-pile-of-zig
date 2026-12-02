enum Mode { Deferred, Immediate }
pure largest(values) { values |> max() }

let ten: Any = 10
let two: Any = 2
let text: Any = "a"
let mode: Mode = .Immediate
let tag: Any = mode
let first = {value: ten}
let second = {value: two}
let third = {value: text}
let fourth = {value: tag}
let greatest = [first, second] |> max()?
let least = [third, second] |> min()?
let tagged = [third, fourth] |> max()?
let singleton = [first] |> max()?
assert greatest == first
assert least == second
assert tagged == fourth
assert singleton == first
assert largest([third, fourth])? == fourth
