##! Qualification-image helper and locked recipe controls, without real Docker or APK mutation.

const fake_docker = r"""
#!/bin/sh
printf '%s\n' "$@" > "$FAKE_DOCKER_ARGS"
if [ "$1" = save ]; then
  output=
  while [ "$#" -gt 0 ]; do
    if [ "$1" = -o ]; then shift; output=$1; fi
    shift
  done
  printf partial-image > "$output"
  case "${FAKE_DOCKER_FAULT:-}" in
    empty) : > "$output" ;;
    signal) kill -TERM "$$" ;;
    interrupt) printf '%s\n' "$$" > "$FAKE_DOCKER_PID"; exec /bin/sleep 30 ;;
  esac
  exit "${FAKE_DOCKER_STATUS:-0}"
fi
if [ "$1" = load ]; then
  exit 0
fi
exit 2
"""

const fake_apk = r"""
#!/bin/sh
case " $* " in
  *' info -v ') cat "$APK_STATE" ;;
  *' add '*)
    for file do case "$file" in *.apk)
      name=${file##*/}; printf '%s\n' "${name%.apk}" >> "$APK_STATE";; esac; done
    case "${APK_FAULT:-}" in
      extra) echo extra-1 >> "$APK_STATE";;
      missing) printf 'base-1\n' > "$APK_STATE";;
      removed) printf 'package-1-r0\n' > "$APK_STATE";;
    esac ;;
  *) exit 3;;
esac
"""

proc require(condition: Bool, message: Str) {
  guard condition else { return Err(error.failure(message)) }
  Ok(())
}

pure package_locks(recipe: Str, arch: Str, machine: Str) -> Result[List[Str], Error] {
  var active = false
  var locks: Map[Int] = {}
  for line in recipe.split("\n") {
    if line.starts_with("FROM ") {
      active = line == "FROM scratch AS apks-" + arch
    } else if active and line.starts_with("ADD ") {
      let match_parts = rx"^ADD --checksum=sha256:([0-9a-f]{64}) (\S+) (/locked/(?:build|qualification)/[^/ ]+\.apk)$".captures(
        line,
      )
      guard match_parts.len() == 4 else { return Err(error.failure("invalid package lock entry")) }
      let sha = match_parts[1]
      let url = match_parts[2]
      let destination = match_parts[3]
      guard destination not in locks.keys() else { return Err(error.failure("duplicate package lock entry")) }
      let mirror = f"https://mirror.17166969.xyz/current/sha256-{sha}.apk"
      let name = destination.split("/")[-1]
      let official = "https://dl-cdn.alpinelinux.org/alpine/v3.24/"
      let urls = [f"{official}{repo}/{machine}/{name}" for repo in ["main", "community"]]
      guard url == mirror or url in urls else {
        return Err(error.failure("package lock URL does not match its content or architecture"))
      }
      locks = locks.set(destination, 1)
    }
  }

  Ok(locks.keys())
}

pure require_locked_recipe(recipe: Str) -> Result[Unit, Error] {
  let amd64 = package_locks(recipe, "amd64", "x86_64")?
  let arm64 = package_locks(recipe, "arm64", "aarch64")?
  guard amd64 == arm64 else { return Err(error.failure("architecture package locks differ")) }
  guard [path for path in amd64 if "/qualification/" in path].len() == 41
    and [path for path in amd64 if "/build/" in path].len() == 2 else {
    return Err(error.failure("qualification package closure changed without review"))
  }
  let changes = [
    line.trim()
    for line in recipe.split("\n")
    if ! line.starts_with("#") and rx"\bapk\b.*\b(?:add|del)\b".matches(line)
  ]
  guard changes.len() == 2 and [line for line in changes if line.starts_with(
    "apk --no-network --no-cache --repositories-file /dev/null ",
  )].len() == 2 else {
    return Err(error.failure("package mutation must use only the locked local inputs"))
  }
  guard recipe.split("RUN --network=none --mount=from=apks,").len() == 3 else {
    return Err(error.failure("package installation must be network isolated"))
  }
  Ok(())
}

pure replace_first(value: Str, old: Str, new: Str) -> Result[Str, Error] {
  let pieces = value.split(old, maxsplit: 1)
  guard pieces.len() == 2 else { return Err(error.failure(f"missing expected recipe fragment: {old}")) }
  Ok(pieces[0] + new + pieces[1])
}

proc record(id: Str, status: Int, stdout: Str, stderr: Str) {
  print (json.encode({id: id, status: status, stdout: stdout, stderr: stderr})?)
  Ok(())
}

proc test_recipe(recipe: Str) {
  require_locked_recipe(recipe)
  record("locked-recipe", 0, "", "")
  let first = [line for line in recipe.split("\n") if line.starts_with("ADD --checksum=") and "/locked/" in line][0]
  let broken = [
    {
      id: "recipe-missing-package",
      value: replace_first(recipe, first + "\n", "")?,
    },
    {
      id: "recipe-malformed-checksum",
      value: replace_first(recipe, first, first.replace("--checksum=sha256:", with: "--checksum=sha256:bad"))?,
    },
    {
      id: "recipe-network-install",
      value: replace_first(recipe, "RUN --network=none --mount=from=apks,", "RUN --mount=from=apks,")?,
    },
    {
      id: "recipe-online-add",
      value: replace_first(recipe, "apk --no-network --no-cache --repositories-file /dev/null add", "apk add")?,
    },
    {
      id: "recipe-online-del",
      value: replace_first(recipe, "apk --no-network --no-cache --repositories-file /dev/null del", "apk del")?,
    },
  ]
  for item in broken {
    match require_locked_recipe(item.value) {
      Ok(_) => return Err(error.failure(f"bad recipe accepted: {item.id}"))
      Err(failure) => record(item.id, 1, "", failure.message)
    }
  }

  Ok(())
}

proc test_installer(recipe: Str, scratch_path: Path, bin_dir: Path) {
  let installer = scratch_path / "install-apks.sh"
  let pieces = recipe.split("COPY <<'APKS' /install-apks\n", maxsplit: 1)
  require(pieces.len() == 2, "missing exact locked installer")
  let script = pieces[1].split("\nAPKS\n", maxsplit: 1)
  require(script.len() == 2, "missing locked installer terminator")
  installer.write(script[0])
  (bin_dir / "apk").write(fake_apk, mode: 0o755)
  let state = scratch_path / "apk-state"
  let package = scratch_path / "package-1-r0.apk"
  package.write("")
  let stdout = scratch_path / "apk-stdout"
  let stderr = scratch_path / "apk-stderr"
  for fault in ["", "extra", "missing", "removed"] {
    state.write("base-1\n")
    let status = process.run(
      process.command_argv(
        p"/bin/sh",
        [p"/bin/sh", installer, package],
        env: {PATH: bin_dir.display() + ":/usr/bin:/bin", APK_STATE: state, APK_FAULT: fault},
        stdout:,
        stderr:,
        timeout: 15s,
      ),
    )?
    let expected = if fault.is_empty() { 0 } else { 1 }
    require(status.exited_with(expected), f"package transaction check failed its control: {fault}")
    record(
      if fault.is_empty() {
        "installer-exact"
      } else {
        f"installer-{fault}"
      },
      status.shell_code()?,
      stdout.read_text()?,
      stderr.read_text()?,
    )
  }

  Ok(())
}

type Outcome = {status: Int, stdout: Str, stderr: Str}

proc image_plan(
  runtime: Path,
  helper: Path,
  arguments: List[Str],
  tar: Str,
  image: Str,
  status: Str,
  fault: Str,
  scratch_path: Path,
  bin_dir: Path,
) -> Command {
  process.command_argv(
    runtime,
    [runtime, helper, "--", @arguments],
    env: {
      PATH: bin_dir.display() + ":/usr/bin:/bin",
      QUALIFICATION_IMAGE_TAR: tar,
      BPOZ_LINUX_QUALIFICATION_IMAGE: image,
      FAKE_DOCKER_STATUS: status,
      FAKE_DOCKER_FAULT: fault,
      FAKE_DOCKER_ARGS: scratch_path / "docker-args",
      FAKE_DOCKER_PID: scratch_path / "docker-pid",
    },
    stdout: scratch_path / "docker-stdout",
    stderr: scratch_path / "docker-stderr",
    timeout: 15s,
  )
}

proc observe(command: Command, scratch_path: Path) -> Result[Outcome, Error] {
  let status = process.run(command)?
  Ok(
    Outcome(
      status: status.shell_code()?,
      stdout: (scratch_path / "docker-stdout").read_text()?,
      stderr: (scratch_path / "docker-stderr").read_text()?,
    ),
  )
}

proc outcome(id: Str, actual: Outcome, expected: Int, diagnostic: Str) {
  require(
    actual.status == expected and actual.stdout.is_empty() and actual.stderr == diagnostic,
    f"{id}: unexpected outcome {actual.status} {actual.stdout}{actual.stderr}",
  )
  record(id, actual.status, actual.stdout, actual.stderr)
  Ok(())
}

proc test_image(runtime: Path, helper: Path, scratch_path: Path, bin_dir: Path) {
  let tar = scratch_path / "image.tar"
  let argv = scratch_path / "docker-args"
  (bin_dir / "docker").write(fake_docker, mode: 0o755)
  let saved = observe(
    image_plan(runtime, helper, ["save"], tar.display(), "image:test", "0", "", scratch_path, bin_dir),
    scratch_path,
  )?
  outcome("image-save", saved, 0, "")
  require(
    tar.read_bytes()? == b"partial-image" and scratch_path.glob("image.tar.tmp.*")?.is_empty(),
    "successful save did not atomically install complete tar",
  )
  let save_args = argv.read_text()?.split("\n")
  require(
    save_args.len() == 5 and save_args[0] == "save" and save_args[1] == "-o" and save_args[2].starts_with(
      tar.display() + ".tmp.",
    ) and save_args[3] == "image:test",
    "wrong exact docker save argv",
  )
  outcome(
    "image-load",
    observe(
      image_plan(runtime, helper, ["load"], tar.display(), "image:test", "0", "", scratch_path, bin_dir),
      scratch_path,
    )?,
    0,
    "",
  )
  require(argv.read_text()? == f"load\n-i\n{tar}\n", "wrong exact docker load argv")
  let failed = scratch_path / "failed.tar"
  outcome(
    "image-failed-save",
    observe(
      image_plan(runtime, helper, ["save"], failed.display(), "image:test", "1", "", scratch_path, bin_dir),
      scratch_path,
    )?,
    1,
    "",
  )
  require(
    ! failed.exists()? and scratch_path.glob("failed.tar.tmp.*")?.is_empty(),
    "failed save left a final or temporary tar",
  )
  let missing = scratch_path / "missing.tar"
  argv.unlink()
  outcome(
    "image-missing-load",
    observe(
      image_plan(runtime, helper, ["load"], missing.display(), "image:test", "0", "", scratch_path, bin_dir),
      scratch_path,
    )?,
    1,
    f"qualification-image: missing cached image tar: {missing}\n",
  )
  require(! argv.exists()?, "missing tar invoked Docker")
  tar.write("previous-image")
  for fault in ["failed", "empty", "signal"] {
    let status = if fault == "failed" { "7" } else { "0" }
    let expected = if fault == "failed" { 7 } else if fault == "signal" { 241 } else { 1 }
    let actual = observe(
      image_plan(runtime, helper, ["save"], tar.display(), "image:test", status, fault, scratch_path, bin_dir),
      scratch_path,
    )?
    let diagnostic = if fault == "empty" {
      let temporary = argv.read_text()?.split("\n")[2]
      f"qualification-image: docker save produced an empty image tar: {temporary}\n"
    } else {
      ""
    }
    outcome(f"image-existing-{fault}", actual, expected, diagnostic)
    require(
      tar.read_text()? == "previous-image" and scratch_path.glob("image.tar.tmp.*")?.is_empty(),
      "failed save replaced previous tar or left temporary bytes",
    )
  }

  argv.unlink()
  outcome(
    "image-usage",
    observe(image_plan(runtime, helper, [], tar.display(), "image:test", "0", "", scratch_path, bin_dir), scratch_path)?,
    2,
    f"usage: {helper} load|save\n",
  )
  require(! argv.exists()?, "invalid CLI invoked Docker")
  outcome(
    "image-missing-tar-env",
    observe(image_plan(runtime, helper, ["save"], "", "image:test", "0", "", scratch_path, bin_dir), scratch_path)?,
    1,
    "qualification-image: QUALIFICATION_IMAGE_TAR is not set\n",
  )
  require(! argv.exists()?, "missing tar environment invoked Docker")
  outcome(
    "image-missing-tag-env",
    observe(image_plan(runtime, helper, ["save"], tar.display(), "", "0", "", scratch_path, bin_dir), scratch_path)?,
    1,
    "qualification-image: BPOZ_LINUX_QUALIFICATION_IMAGE is not set\n",
  )
  require(! argv.exists()?, "missing image environment invoked Docker")
  Ok(())
}

proc test_interruption(runtime: Path, helper: Path, scratch_path: Path, bin_dir: Path) {
  let tar = scratch_path / "interrupted.tar"
  tar.write("previous-image")
  let marker = scratch_path / "docker-pid"
  let child = spawn image_plan(
    runtime,
    helper,
    ["save"],
    tar.display(),
    "image:test",
    "0",
    "interrupt",
    scratch_path,
    bin_dir,
  )?
  defer { child.cancel(kill_after: 1s) }
  for _ in range(0, 200) {
    break when marker.exists()
    time.sleep(10ms)
  }

  require(marker.exists()?, "owned fake Docker child never reached partial-write marker")
  let docker_pid = marker.read_text()?.trim() as Int
  let partials = scratch_path.glob("interrupted.tar.tmp.*")?
  require(
    partials.len() == 1 and partials[0].read_bytes()? == b"partial-image",
    "interruption was not armed on an actual partial tar",
  )
  process.kill(child.pid, signal: "TERM")
  guard let finished = process.wait_timeout([child], 3s)? else {
    return Err(error.failure("interrupted image helper failed to reap"))
  }
  require(
    finished.status.shell_code()? == 143,
    f"interrupted image helper did not return 143: {finished.status.shell_code()?}",
  )
  require(! fp"/proc/{docker_pid}".exists()?, "owned fake Docker subprocess remained live")
  require(
    scratch_path.glob("interrupted.tar.tmp.*")?.is_empty() and tar.read_text()? == "previous-image",
    "interrupted save left a temporary tar or replaced prior image",
  )
  outcome(
    "image-interrupted-save",
    Outcome(
      status: finished.status.shell_code()?,
      stdout: (scratch_path / "docker-stdout").read_text()?,
      stderr: (scratch_path / "docker-stderr").read_text()?,
    ),
    143,
    "",
  )
  Ok(())
}

proc check() {
  let here = process.script_path()?.resolve()?.parent()
  let repository = here.parent().parent().parent()
  let recipe = (repository / "tests/peers/ssh/Dockerfile.openssh").read_text()?
  let runtime = p"/proc/self/exe".resolve()?
  let helper = here / "qualification_image.xsh"
  let scratch = fs.tempdir()?
  defer { scratch.close() }
  let scratch_path = scratch.host_path()?
  let bin_dir = scratch_path / "bin"
  bin_dir.mkdir()
  test_recipe(recipe)
  test_installer(recipe, scratch_path, bin_dir)
  test_image(runtime, helper, scratch_path, bin_dir)
  test_interruption(runtime, helper, scratch_path, bin_dir)
  print "test-qualification-image: 14/14 original lock/installer/image controls; 7/7 additional image refusal and interruption controls"
  Ok(())
}

match check() {
  Ok(_) => exit 0
  Err(failure) => {
    eprint $failure.message
    exit 1
  }
}
