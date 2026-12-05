proc start() [error] -> Result[ProcessHandle] {
  return spawn run true ?
}
