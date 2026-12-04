type Marker[T] = {name: Str}
let values = [{name: "plain"}]
let more = values.push(Marker(name: "unobservable"))
