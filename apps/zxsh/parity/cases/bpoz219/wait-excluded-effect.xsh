proc denied(handle: ProcessHandle) {
  without process { let _ = wait handle }
}
