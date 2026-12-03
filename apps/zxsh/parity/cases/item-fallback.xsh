error Refusal = refused
pure refuse() -> Result[Int, Refusal] { Err(.refused("busy")) }
assert (refuse() ?? { .message.byte_len() }) == 4
assert (refuse() ?? { |failure| failure.message.byte_len() }) == 4
var handled = 0
let good = Ok(7) ?? { handled += 1; let message = .message; message.byte_len() }
assert good == 7
assert handled == 0
type Entry = {count: Int}
let absent: Entry? = null
assert (absent ?? {count: 3}).count == 3
