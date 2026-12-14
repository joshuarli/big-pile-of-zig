proc incompatible() [error] -> Result[Result[List[Str]]] {
 var values = []
 values = values.push("one")
 let wrapped = Ok(values)
 wrapped
}
