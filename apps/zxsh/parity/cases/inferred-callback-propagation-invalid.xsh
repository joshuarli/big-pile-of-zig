proc relay(callback, value) { callback(value)? }
pure identity(value) { value }
let invalid = relay(identity, 1)?
