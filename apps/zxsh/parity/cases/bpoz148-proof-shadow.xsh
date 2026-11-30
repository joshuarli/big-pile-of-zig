let value: Str? = "outer"
let available = value != null
{ let value: Str? = null; guard available else { exit 1 }; let checked: Str = value }
