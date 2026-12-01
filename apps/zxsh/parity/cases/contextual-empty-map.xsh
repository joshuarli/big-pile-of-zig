type Child = {options: Map[Str]}
type Envelope = {options: Map[Int], nested: Child}
let value: Envelope = {options: {}, nested: {options: {}}}
print ${value.options.len()} ${value.nested.options.len()}
