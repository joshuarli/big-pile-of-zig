type Event = {action: Int}
proc outer(event: Event) [error] -> Result[Unit] {
  let result = event.action
  result
}
