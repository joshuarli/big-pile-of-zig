pure choose(value, replacement) { var local = value; local = replacement; local }
let unresolved = choose(Err("first"), Err("second"))
