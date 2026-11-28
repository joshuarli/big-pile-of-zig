# An Err that leaves a call whose result is wanted is reported with a
# runtime.error header before the traceback.
proc read() -> Int {
  let size = env.int("ZXSH_PARITY_SIZE", 1)?
  size
}
let value = read()
print $value
