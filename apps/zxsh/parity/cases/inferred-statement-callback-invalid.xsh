pure pair(callback, value) { callback(value); callback(value); 2 }
pure keep(value) { value }
print pair(keep, 42)
