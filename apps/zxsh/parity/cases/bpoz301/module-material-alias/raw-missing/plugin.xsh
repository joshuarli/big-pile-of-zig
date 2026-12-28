##! Module fixture.
let private = "secret"
## Export.
export let visible: Str = "public"
## Export.
export let count: Int = 7
## Export.
export let optional: Str? = null
## Export.
export pure greet(name: Str)->Str { name.upper() }
