type Object = Map[Str, Any]
let node: Object = {foo: 1}
let value: Any = if true { {data: {r0: null}, errors: ["bad"]} } else if false { {data: {r0: null}, errors: ["alias"]} } else { {data: {r0: node}} }
