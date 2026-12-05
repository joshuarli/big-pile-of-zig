pure scaled(value: Int, factor: Int = 3) -> Int {
  value * factor
}

pure apply(callback) {
  callback(factor: 2)
}

print apply(scaled)
