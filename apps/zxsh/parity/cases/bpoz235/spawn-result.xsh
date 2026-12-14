let launched: Result[ProcessHandle, ProcessError] = spawn run true
let child = launched?
let done: Result[Status, ProcessError] = wait child
let status = done?
print $status.success
