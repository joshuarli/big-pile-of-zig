type R = {url: Str}
let rows: List[R] = [{url: "a"}]
var seen = []
rows |> each { |r| seen += [r.url] }
assert seen == ["a"]
