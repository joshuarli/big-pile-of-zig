proc failing(value: Int) -> Int { 1 / (value - value) }
let _ = utils.cache(failing, [1])
