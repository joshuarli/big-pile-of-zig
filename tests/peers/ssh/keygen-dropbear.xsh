##! Generate the pinned disposable Dropbear host key as the invoking identity.
##! Require ordinary readable files with the donor's restrictive mode.

proc generate(image: Str, keys: Path, key: Str) -> Result[Int, Error] {
  let identity = unix.id()?
  let uid = identity.euid
  let user = f"{uid}:{identity.egid}"
  let mount = f"{keys}:/keys"
  let file = f"/keys/{key}"
  let status = run.status --timeout=120s docker run --rm --user $user --entrypoint dropbearkey -v $mount $image -t \
    ed25519 -f $file
  let code = status.shell_code()?
  return Ok(code) when code != 0

  for name in [key, f"{key}.pub"] {
    let path = keys / name
    let info = fs.stat(path, follow_symlinks: false)?
    fail f"not a readable nonempty regular file: {name}" unless info.kind == "file" and info.size > 0 and fs.access(
      path,
      read: true,
      follow_symlinks: false,
    )
    fail f"unexpected owner or mode for {name}" unless info.uid == uid and info.mode % 0o10000 == 0o600
    print f"dropbear-keygen: {name} owner/mode {uid}:600 verified"
  }

  Ok(0)
}

if args.len() != 3 {
  eprint "usage: keygen-dropbear.xsh IMAGE KEY_DIRECTORY KEY_NAME"
  exit 2
}

let key = args[2]
exit 2 when key in ["", ".", ".."] or "/" in key

match generate(args[0], fp"{args[1]}", key) {
  Ok(code) => exit code
  Err(problem) => {
    eprint f"dropbear-keygen: {problem.message}"
    exit 1
  }
}
