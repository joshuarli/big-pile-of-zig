pure has(item, container) {
  item in container
}

let invalid = has(true, [1])
let other = has("key", 7)
