let child = spawn run sh -c "printf '%s\n' \"$0\"" ?
let finished = process.wait_timeout([child], 5s)?
assert finished != null
