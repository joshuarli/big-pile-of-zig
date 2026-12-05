proc join(handle: ProcessHandle) [process] {
  wait handle
}
let child = spawn run true ?
let status = join(child)?
assert status.ok
print ${status.shell_code()?}
