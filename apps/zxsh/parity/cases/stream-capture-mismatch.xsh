error CaptureFailure = Failed(message: Str)
error OtherFailure = Changed(message: Str)
stream failing(other: Result[Int, OtherFailure]) [error] -> Stream[Int] { yield other? }
proc captured(other: Result[Int, OtherFailure]) [error] -> Result[Int, CaptureFailure] {
  try { let copied = [item for item in failing(other)]; copied.len() }
}
