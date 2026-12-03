proc inferred(value: Int) -> Int { value }
let local = inferred
export let public = local
