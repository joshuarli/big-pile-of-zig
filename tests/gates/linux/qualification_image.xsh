##! Atomically load/save the durable Linux qualification image cache.
##! Host-side CI invokes this helper through the pinned qualification XSH launcher.

# Entry hooks let the runtime cancel and reap the owned command, then execute
# the registered cleanup. Shell-facing stop codes remain 128 + signal.
on INT [process] { exit 130 }
on TERM [process] { exit 143 }
on HUP [process] { exit 129 }
on QUIT [process] { exit 131 }

proc docker_status(arguments: List[Str]) -> Result[Int, Error] {
  let status = process.run(process.command_argv("docker", arguments))?
  # Match subprocess.Popen.wait followed by Python SystemExit: an ordinary
  # exit is unchanged, a child killed by a signal exits as (-signal) mod 256.
  return Ok(256 - status.signal_number()?) when status.signaled()
  Ok(status.shell_code()?)
}

proc unlink_temporary(path: Path) -> Result[Unit, Error] {
  match path.unlink() {
    Ok(_) => Ok(())
    Err(failure) => {
      return Ok(()) when failure.errno == 2
      Err(failure)
    }
  }
}

proc save_image(tar: Path, image: Str) -> Result[Int, Error] {
  let temporary = fp"{tar}.tmp.{process.current_pid()?}"
  defer { unlink_temporary(temporary) }
  let status = docker_status(["docker", "save", "-o", temporary.display(), image])?
  return Ok(status) when status != 0
  if temporary.kind(follow_symlinks: true)? != "file" {
    eprint f"qualification-image: docker save produced an empty image tar: {temporary}"
    return Ok(1)
  }
  if fs.stat(temporary)?.size == 0 {
    eprint f"qualification-image: docker save produced an empty image tar: {temporary}"
    return Ok(1)
  }
  fs.fsync(temporary)
  temporary.rename(to: tar, overwrite: true)
  fs.fsync(tar.parent())
  Ok(0)
}

proc qualification_image(arguments: List[Str]) -> Result[Int, Error] {
  if arguments.len() != 1 or !(arguments[0] in ["load", "save"]) {
    eprint f"usage: {process.script_path()?.display()} load|save"
    return Ok(2)
  }
  let tar_value = e"QUALIFICATION_IMAGE_TAR" ?? ""
  let image = e"BPOZ_LINUX_QUALIFICATION_IMAGE" ?? ""
  if tar_value.is_empty() {
    eprint "qualification-image: QUALIFICATION_IMAGE_TAR is not set"
    return Ok(1)
  }
  if arguments[0] == "save" and image.is_empty() {
    eprint "qualification-image: BPOZ_LINUX_QUALIFICATION_IMAGE is not set"
    return Ok(1)
  }
  let tar = fp"{tar_value}"
  if arguments[0] == "load" {
    guard tar.kind(follow_symlinks: true)? == "file" else {
      eprint f"qualification-image: missing cached image tar: {tar}"
      return Ok(1)
    }
    return docker_status(["docker", "load", "-i", tar.display()])
  }
  save_image(tar, image)
}

match qualification_image(args) {
  Ok(code) => { exit code }
  Err(failure) => {
    eprint f"qualification-image: {failure.message}"
    exit 1
  }
}
