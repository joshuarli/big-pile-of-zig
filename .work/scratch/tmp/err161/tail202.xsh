proc tail() [process, error] {
  run.capture --bytes true
}
let result: Bool = tail()
