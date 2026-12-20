type Object = Map[Str, Any]
var value: Any = null
let node: Object = {foo: 1}
value = if true { {data: {r0: null}, errors: ["bad"]} } else if false { {data: {r0: null}, errors: ["alias"]} } else { {data: {r0: node}} }
