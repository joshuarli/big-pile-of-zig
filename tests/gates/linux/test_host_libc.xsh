##! Direct-host capability and guard controls; never run an egress probe here.
##! Use the verified absolute runtime selected by the qualification launcher.

use host_libc

proc require(condition: Bool, message: Str) {
  guard condition else { return Err(error.failure(message)) }
  Ok(())
}

proc expect_reject(answer: Result[host_libc.Identity, Error], needle: Str) {
  match answer {
    Ok(_) => return Err(error.failure(f"unexpected native capability acceptance: {needle}"))
    Err(failure) => require(needle in failure.message, failure.message)
  }
}

proc check(arguments: List[Str]) {
  guard arguments.len() == 1 else {
    return Err(error.failure("usage: test_host_libc.xsh ABSOLUTE-GATE-EXECUTABLE"))
  }
  let runtime = p"/proc/self/exe".resolve()?
  let gate = fp"{arguments[0]}"
  let host = system.uname()?
  let gate_before = gate.resolve()?
  if gate.starts_with(p"/proc") {
    require(gate_before != runtime, "gate shell was replaced with the static test runtime")
  }

  require(
    host_libc.system_getconf(p"/usr/bin/getconf") and host_libc.system_getconf(p"/bin/getconf"),
    "native system getconf aliases rejected",
  )
  for path in [p"/usr/bin-extra/getconf", p"/usr/bin/nested/getconf", p"/usr/bin/other", p"/tmp/getconf"] {
    require(! host_libc.system_getconf(path), f"out-of-contract executable accepted: {path}")
  }

  let observed = host_libc.observe(gate)?
  let static = host_libc.observe(runtime)?
  require(observed == static, "static parent did not select the same supported host reporters")
  require(
    host_libc.inspect_donor(runtime, host.machine, p"/", true)? == null,
    "static XSH was treated as a dynamic witness",
  )

  let glibc = host_libc.Witness(family: "glibc", loader: p"/one/loader", reporter: p"/bin/one")
  let same = host_libc.Witness(family: "glibc", loader: p"/one/loader", reporter: p"/bin/two")
  let mixed = host_libc.Witness(family: "musl", loader: p"/two/loader", reporter: p"/bin/three")
  let other = host_libc.Witness(family: "glibc", loader: p"/two/loader", reporter: p"/bin/four")
  require(host_libc.select([glibc, same])? == glibc, "identical resolved loader witnesses disagree")
  require(host_libc.select([]) is Err(_), "no dynamic witnesses accepted")
  require(host_libc.select([glibc, mixed]) is Err(_), "mixed libc families accepted")
  require(host_libc.select([glibc, other]) is Err(_), "distinct same-family loaders accepted")

  let scratch = fs.tempdir()?
  defer { scratch.close() }
  let root = scratch.host_path()?
  let alias = root / "gate-alias"
  alias.symlink(to: gate)
  require(host_libc.observe(alias)? == observed, "symlink alias did not preserve native reporter identity")
  expect_reject(host_libc.observe(p"relative"), "absolute")
  expect_reject(host_libc.observe(root / "missing"), "missing actual gate executable")

  let script = process.script_path()?.parent() / "direct_host_capabilities.xsh"
  let probe = process.script_path()?.parent() / "probe.xsh"
  let stdout = root / "stdout"
  let stderr = root / "stderr"
  let fake = root / "getconf"
  fake.write("#!/bin/sh\nprintf reached > \"$BPOZ_FAKE_GETCONF_MARKER\"\nexit 99\n", mode: 0o700)
  let marker = root / "fake-called"
  let status = process.run(
    process.command_argv(
      runtime,
      [runtime, script, "--", gate],
      env: {PATH: root.display() + ":/usr/bin:/bin", BPOZ_FAKE_GETCONF_MARKER: marker},
      stdout:,
      stderr:,
    ),
  )?
  require(status.exited_with(0) and ! marker.exists()?, "PATH fake getconf was selected or direct capability failed")
  let fields = json.decode(stdout.read_text()?)?.require(Map[Any])?
  require(
    (fields.get("libc") ?? null) == observed.family
      and (fields.get("libc_version") ?? null) == observed.version
      and (fields.get("abi") ?? null) == host.machine,
    "direct CLI capability disagrees with the supported host",
  )

  let override = process.run(
    process.command_argv(
      runtime,
      [runtime, script, "--", gate],
      env: {LD_LIBRARY_PATH: root},
      stdout:,
      stderr:,
    ),
  )?
  require(
    override.exited_with(1) and stdout.read_text()?.is_empty()
      and "ambiguous dynamic loader environment override" in stderr.read_text()?,
    "dynamic loader override accepted",
  )
  let relative = process.run(process.command_argv(runtime, [runtime, script, "--", "relative"], stdout:, stderr:))?
  require(relative.exited_with(1) and stdout.read_text()?.is_empty(), "relative CLI donor accepted")

  let unarmed = process.run(
    process.command_argv(runtime, [runtime, probe], env: {BPOZ_ISOLATED_PROBE: "0"}, stdout:, stderr:),
  )?
  require(
    unarmed.exited_with(1) and "requires the qualified gate opt-in" in stderr.read_text()?,
    "unguarded probe accepted",
  )
  (root / "marker").write("")
  let visible = process.run(
    process.command_argv(runtime, [runtime, probe, "--", root], env: {BPOZ_ISOLATED_PROBE: "1"}, stdout:, stderr:),
  )?
  require(visible.exited_with(1) and "denied source is visible" in stderr.read_text()?, "visible marker accepted")
  require(gate.resolve()? == gate_before, "observed gate executable disappeared or changed")
  print "test-host-libc: supported actual host, static parent, mixed/absent/relative and loader guards, absolute reporter and probe refusal controls passed"
  Ok(())
}

match check(args) {
  Ok(_) => exit 0
  Err(failure) => {
    eprint $failure.message
    exit 1
  }
}
