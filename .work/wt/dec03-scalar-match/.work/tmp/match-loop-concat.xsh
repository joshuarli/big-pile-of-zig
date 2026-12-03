proc mutate() [] -> Int {
  var text: Str? = "word"
  if text != null {
    var i = 0
    while i < 2 {
      let _ = text + "-suffix"
      match i { 0 => { text = null }; else => {} }
      i += 1
    }
  }
  0
}
assert mutate() == 0
