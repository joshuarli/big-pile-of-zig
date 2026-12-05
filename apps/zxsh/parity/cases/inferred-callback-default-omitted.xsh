pure scaled(value: Int, factor: Int = 3, offset: Int = 1) -> Int {
  value * factor + offset
}

pure apply(callback, value) {
  callback(value)
}

pure apply_named(callback, value) {
  callback(value: value)
}

pure unit_call(callback) {
  callback()
}

pure seven(base: Int = 7) -> Int { base }

print apply(scaled, 4)
print apply_named(scaled, 5)
print unit_call(seven)
