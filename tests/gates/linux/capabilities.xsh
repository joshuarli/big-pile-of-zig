##! Report native Linux qualification capabilities.
##! Libc identity comes from the independently verified qualification image,
##! not from introspection of the interpreter's own executable.

if args.len() != 2 or !(args[0] in ["musl", "glibc"]) {
  eprint "usage: capabilities.xsh musl|glibc VERSION"
  exit 2
}
let host = system.uname()?
if host.sysname != "Linux" {
  eprint "capabilities: Linux host required"
  exit 1
}
let stats = fs.statvfs(p".")?
print codec.encode("json", {
  abi: host.machine,
  filesystem_available_blocks: stats.blocks_available,
  filesystem_block_bytes: stats.fragment_size,
  kernel: host.release,
  libc: args[0],
  libc_version: args[1],
})?
