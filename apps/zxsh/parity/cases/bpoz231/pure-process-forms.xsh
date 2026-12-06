pure spawned() -> Int { let h = spawn run true; 1 }
pure planned(c: Command) -> Int { let h = spawn c; 1 }
pure captured() -> Int { let h = spawn run.text echo; 1 }
pure piped() -> Int { let h = spawn run a | run b; 1 }
pure waited(h: ProcessHandle) -> Int { let s = wait h; 1 }
