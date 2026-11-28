let runtime = 1
const FROM_RUNTIME = runtime + 1
pure helper() -> Int {
  1
}
const FROM_CALL = helper()
const OVERFLOW = 9223372036854775807 + 1
const REMAINDER = 5 % 0
const MIXED = "a" + 1
const FORMATTED = f"x{1}"
const CHOSEN = if true { 1 } else { 2 }
const UNKNOWN = nowhere
proc body() {
  const LOCAL = 1 / 0
}
