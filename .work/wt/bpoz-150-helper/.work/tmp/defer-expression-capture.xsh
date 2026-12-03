proc close(message: Str) [io] { print $message }
proc main() [io, error] {
  var message = "before"
  defer close(message)
  message = "after"
}
