pure sweep(items, callback) { for item in items { callback(item) }; 1 }
pure keep(value) { value }
let rejected = sweep([1], keep)
