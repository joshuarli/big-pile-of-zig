##! Direct Linux-host qualification capabilities for the explicit dynamic libc profile.
##! This route is distinct from the separately admitted immutable OCI image.

use host_libc

proc check(arguments: List[Str]) -> Result[Int, Error] {
  guard arguments.len() == 1 else {
    eprint "usage: direct_host_capabilities.xsh ABSOLUTE-GATE-EXECUTABLE"
    return Ok(2)
  }
  let identity = host_libc.observe(fp"{arguments[0]}")?
  let host = system.uname()?
  let stats = fs.statvfs(p".")?
  print (codec.encode(
    "json",
    {
      abi: host.machine,
      filesystem_available_blocks: stats.blocks_available,
      filesystem_block_bytes: stats.fragment_size,
      kernel: host.release,
      libc: identity.family,
      libc_version: identity.version,
    },
  )?)
  Ok(0)
}

match check(args) {
  Ok(code) => exit code
  Err(failure) => {
    eprint $failure.message
    exit 1
  }
}
