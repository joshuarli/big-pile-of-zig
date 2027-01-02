##! Revision-bound XSH reference producer and qualification driver.
##! Run with the independently pinned Stuff XSH runtime, not the candidate ZXSH.
const triple = "x86_64-unknown-linux-musl"
const products = ["xsh", "xsht", "xsh-test-helper"]
const origin = "https://github.com/laputa-systems/xsh"
const image_platform = "linux/amd64"

type Candidate = {revision: Str}

type Pins = {foundation: Str, target: Str}

const unmeasured = ["mountpoint", "nc", "ping", "ping6", "ss", "tracepath", "traceroute", "uu-cksum-1", "uu-head"]

proc checked(argv: List[Str]) [process, error, io] {
  let words = argv.require(NonEmpty[Str])?
  let status = run.status @words
  fail f"command failed: {argv.join(" ")}" unless status.ok
}

proc captured(argv: List[Str]) -> Result[Str, Error] {
  let words = argv.require(NonEmpty[Str])?
  let result = run.capture --text @words
  fail f"command failed: {argv.join(" ")}: {result.stderr}" unless result.status.ok
  result.stdout
}

pure valid_revision(revision: Str) -> Bool {
  rx"^[0-9a-f]{40}$".matches(revision)
}

pure valid_run(name: Str) -> Bool {
  rx"^[A-Za-z0-9][A-Za-z0-9_-]*$".matches(name)
}

pure root_path(path: Str) -> Result[Path, Error] {
  fail "ROOT must be an absolute directory outside /tmp" unless path.starts_with("/") and path != "/tmp" and ! path.starts_with(
    "/tmp/",
  ) and path != "/"
  fp"{path}"
}

proc checkout(revision: Str, root: Path) -> Result[Str, Error] {
  fail "invalid revision" unless valid_revision(revision)
  let source = root / "xsh"
  let head = captured(["git", "-C", source.display(), "rev-parse", "HEAD"])?.trim()
  fail f"{source} is not at {revision}" unless head == revision
  fail f"{source} has local changes" unless captured(
    ["git", "-C", source.display(), "status", "--porcelain", "--untracked-files=no"],
  )? == ""
  let lock = (source / "dev/images.lock").read_text()?.split("\n")
  fail "invalid fixture image lock" unless lock.len() >= 2 and lock[0] != ""
  fail "fixture image was built from another Dockerfile.test" unless lock[1] == hash.sha256(source / "Dockerfile.test")?.hex()
  lock[0]
}

proc run_name(name: Str) [error] {
  fail "invalid reference run name" unless valid_run(name)
}

proc artifact_dir(root: Path) -> Path {
  root / f"xsh/target/{triple}/verification"
}

pure docker_arguments(root: Path, readonly = false) -> List[Str] {
  let mount = f"{root}:{root}" + (if readonly { ":ro" } else { "" })
  ["docker", "run", "--rm", "--init", "--platform", image_platform, "-v", mount, "-w", f"{root}/xsh"]
}

proc make_room(root: Path) {
  let uid = captured(["id", "-u"])?.trim()
  checked(["sudo", "install", "-d", "-o", uid, root.display()])
}

proc checkout_candidate(repo: Path, root: Path) -> Result[Str, Error] {
  let target = json.decode((repo / "apps/zxsh/compat/candidate.json").read_text()?)?.require(Candidate)?.revision
  fail "invalid candidate revision" unless valid_revision(target)
  make_room(root)
  checked(["git", "clone", "--quiet", origin, f"{root}/xsh"])
  checked(["git", "-C", f"{root}/xsh", "checkout", "--quiet", "--detach", target])
  checked(["git", "config", "--global", "--add", "safe.directory", f"{root}/xsh"])
  target
}

proc build_reference(revision: Str, root: Path) {
  let image = checkout(revision, root)?
  let arguments = [
    @docker_arguments(root),
    "-e",
    "CARGO_INCREMENTAL=0",
    "-e",
    "GIT_CONFIG_COUNT=1",
    "-e",
    "GIT_CONFIG_KEY_0=safe.directory",
    "-e",
    f"GIT_CONFIG_VALUE_0={root}/xsh",
    image,
    "cargo",
    "build",
    "--locked",
    "--profile",
    "verification",
    "--target",
    triple,
    "-p",
    "xsh",
    "-p",
    "xsht",
    "--bin",
    "xsh",
    "--bin",
    "xsht",
    "--bin",
    "xsh-test-helper",
  ]
  checked(arguments)
  checked(["sudo", "chown", "-R", "1000:1000", root.display()])
  for product in products {
    print f"{hash.sha256(artifact_dir(root) / product)?.hex()}  {product}"
  }
}

proc prune_build(root: Path) [fs, process, error, io] {
  let target = root / "xsh/target"
  let entries = captured(["find", target.display(), "-mindepth", "1", "-maxdepth", "1", "-print0"])?.split("\0")
  for entry in entries {
    continue when entry == "" or entry == f"{target}/{triple}"
    checked(["sudo", "rm", "-rf", "--", entry])
  }

  let dir = artifact_dir(root)
  let unused = ["deps", "build", "incremental", ".fingerprint", "examples"]
  let bin_entries = captured(["find", dir.display(), "-mindepth", "1", "-maxdepth", "1", "-print0"])?.split("\0")
  for entry in bin_entries {
    continue when entry == ""
    let path = fp"{entry}"
    if path.name() in unused or path.name().ends_with(".d") { checked(["sudo", "rm", "-rf", "--", entry]) }
  }
}

pure ipv6_options(enabled: Bool) -> List[Str] {
  if enabled {
    ["--sysctl", "net.ipv6.conf.all.disable_ipv6=0", "--sysctl", "net.ipv6.conf.default.disable_ipv6=0"]
  } else {
    []
  }
}

proc fixture_start(root: Path, image: Str, fixture: Str, work: Path, ipv6: Bool) {
  checked(
    [
      "docker",
      "run",
      "-d",
      "--init",
      "--platform",
      image_platform,
      "--name",
      fixture,
      "-v",
      f"{root}:{root}",
      "-w",
      work.display(),
      @ipv6_options(ipv6),
      "--security-opt",
      "apparmor=unconfined",
      image,
      "tail",
      "-f",
      "/dev/null",
    ],
  )
}

proc fixture_remove(fixture: Str) {
  let _ = captured(["docker", "rm", "-f", fixture])?
}

proc install_openssl(fixture: Str) {
  let _ = captured(["docker", "exec", fixture, "apk", "add", "--no-cache", "openssl=3.5.10-r0"])?
}

proc native_inner(root: Path, name: Str) {
  run_name(name)
  fail "native reference setup must start as root inside its fixture" unless unix.id()?.euid == 0
  let _ = captured(["apk", "add", "--no-cache", "openssl=3.5.10-r0"])?
  checked(["mkdir", "-p", f"{root}/scratch"])
  checked(["chown", "-R", "1000:1000", root.display()])
  # Match the former setpriv process identity and fail on any partial credential change.
  unix.set_credentials(uid: 1000, gid: 1000, groups: [1000])
  let id = unix.id()?
  fail "reference uid/gid/groups mismatch" unless id.uid == 1000 and id.euid == 1000 and id.gid == 1000 and id.egid == 1000 and id.supplementary == [
    1000,
  ]
  let log = root / f"{name}.log"
  log.write("")
  let binary = f"{artifact_dir(root)}/xsht"
  let command = process.command_argv(
    binary,
    [binary, "test", "--events-jsonl", f"{root}/{name}.jsonl"],
    cwd: root / "xsh",
    env: {HOME: "/home/compat", USER: "compat", LOGNAME: "compat", TMPDIR: f"{root}/scratch"},
    stdout: log,
    stderr: log,
    stdout_append: true,
    stderr_append: true,
  )
  # Native process creation mask; both streams append to one initially empty log.
  let status = process.run(command, umask: 0o022)?
  if ! status.ok { print f"suite exit {status.shell_code()?}" }
  fail "reference events missing" unless (root / f"{name}.jsonl").exists()
}

proc native_run(revision: Str, root: Path, name: Str) {
  run_name(name)
  let image = checkout(revision, root)?
  # Mount the independently bootstrapped static host runtime and this driver read-only.
  # Do not run the candidate ZXSH or reference xsht as orchestration.
  let runtime = captured(["readlink", "-f", f"/proc/{process.current_pid()?}/exe"])?.trim()
  let script = captured(["realpath", process.script_path()?.display()])?.trim()
  fail "reference driver must mount regular runtime and source files" unless fp"{runtime}".kind()? == "file" and fp"{script}".kind()? == "file"
  checked(
    [
      @docker_arguments(root),
      @ipv6_options(p"/proc/net/if_inet6".exists()?),
      "--security-opt",
      "apparmor=unconfined",
      "-v",
      f"{runtime}:/reference-driver/xsh:ro",
      "-v",
      f"{script}:/reference-driver/reference.xsh:ro",
      image,
      "/reference-driver/xsh",
      "/reference-driver/reference.xsh",
      "native-inner",
      "/reference-driver",
      root.display(),
      name,
    ],
  )
  let log = (root / f"{name}.log").read_text()?.trim_end().split("\n")
  print (log[-1])
  fail "reference events missing" unless (root / f"{name}.jsonl").exists()
}

proc provenance(revision: Str, root: Path, name: Str) -> Result[Str, Error] {
  run_name(name)
  let image = checkout(revision, root)?
  let docker = [@docker_arguments(root, readonly: true), image]
  let rustc = captured([@docker, "rustc", "--version"])?.trim()
  let verbose = captured([@docker, "rustc", "-vV"])?.split("\n")
  let commits = [line["commit-hash: ".count_chars()..] for line in verbose if line.starts_with("commit-hash: ")]
  let llvm_versions = [line["LLVM version: ".count_chars()..] for line in verbose if line.starts_with("LLVM version: ")]
  fail "missing rustc commit or LLVM version" unless commits.len() == 1 and llvm_versions.len() == 1
  let cargo = captured([@docker, "cargo", "--version"])?.trim()
  let system = "Alpine Linux " + captured([@docker, "cat", "/etc/alpine-release"])?.trim()
  let installed = captured([@docker, "apk", "list", "-I", "musl"])?
  let versions = [
    line.split(" ")[0]["musl-".count_chars()..]
    for line in installed.split("\n")
    if line.starts_with("musl-") and rx"^musl-[0-9]".matches(line)
  ]
  fail "missing or ambiguous native musl version" unless versions.len() == 1
  let day = time.format(fs.stat(root / f"{name}.jsonl")?.mtime_ns, "%Y-%m-%d", utc: true)?
  json.encode(
    {
      revision: revision,
      build: {
        cargo_lock_sha256: hash.sha256(root / "xsh/Cargo.lock")?.hex(),
        dockerfile: "Dockerfile.test",
        dockerfile_sha256: hash.sha256(root / "xsh/Dockerfile.test")?.hex(),
        command: f"cargo build --locked --profile verification --target {triple} -p xsh -p xsht --bin xsh --bin xsht --bin xsh-test-helper",
        container_image: image,
        container_platform: image_platform,
        date: day,
        environment: {
          CARGO_INCREMENTAL: "0",
        },
        profile: "verification",
        script: "scripts/zxsh-reference.xsh build",
        directory: f"{root}/xsh",
        source: f"clean detached git checkout at {revision}",
        target: triple,
      },
      environment: {
        container_user: "compat (uid 1000, gid 1000)",
        libc: f"musl {versions[0]}",
        os: system,
        umask: "0022",
        native_run: {
          command: f"TMPDIR={root}/scratch ./target/{triple}/verification/xsht test --events-jsonl EVENTS",
          cwd: "repository root",
          home: "/home/compat",
          script: "scripts/zxsh-reference.xsh run",
          tmpdir: f"{root}/scratch",
          security_options: [
            "apparmor=unconfined",
          ],
          umask: "0022",
          user: "compat (uid 1000, gid 1000, groups 1000)",
        },
      },
      toolchain: {
        cargo: cargo,
        host: triple,
        linker: "rust-lld",
        llvm: llvm_versions[0],
        rustc: rustc,
        rustc_commit: commits[0],
      },
    },
    pretty: true,
  )?
}

type ReferenceHashes = {xsh_sha256: Str, xsht_sha256: Str, xsh_test_helper_sha256: Str}

proc inventory(repo: Path, revision: Str, root: Path, name: Str) {
  let target = repo / f"apps/zxsh/compat/inventory/linux-x86-64-musl/{revision}"
  let previous_tests = (target / "tests.tsv").read_text()?
  let previous_ref = (target / "reference.json").read_text()?
  let before = json.decode(previous_ref)?.require(ReferenceHashes)?
  let description = root / f"{name}.provenance.json"
  description.write(provenance(revision, root, name)? + "\n")
  # The existing inventory oracle remains the independently verified implementation;
  # this port changes the command orchestration, never the recorded outcomes.
  checked(
    [
      "python3",
      "-I",
      f"{repo}/scripts/zxsh-inventory.py",
      "--target",
      revision,
      "--xsht",
      f"{artifact_dir(root)}/xsht",
      "--linux-events",
      f"{root}/{name}.jsonl",
      "--reference-provenance",
      description.display(),
    ],
  )
  let after = json.decode((target / "reference.json").read_text()?)?.require(ReferenceHashes)?
  fail "the committed inventory has other outcomes" unless previous_tests == (target / "tests.tsv").read_text()?
  # A structural type check preserves the other receipt fields, including volatile event hashes.
  fail "the committed inventory is of other binaries (xsh_sha256)" unless before.xsh_sha256 == after.xsh_sha256
  fail "the committed inventory is of other binaries (xsht_sha256)" unless before.xsht_sha256 == after.xsht_sha256
  fail "the committed inventory is of other binaries (xsh_test_helper_sha256)" unless before.xsh_test_helper_sha256 == after.xsh_test_helper_sha256
  print ((target / "reference.json").read_text()?)
}

proc exact_file(root: Path, name: Str) -> Result[Path, Error] {
  let paths = captured(["find", root.display(), "-name", name, "-type", "f", "-print0"])?.split("\0")
  let matches = [path for path in paths if path != ""]
  fail f"expected one {name} under {root}" unless matches.len() == 1
  fp"{matches[0]}"
}

# Compare only the outcomes from two complete reference runs. Inventory
# generation still uses its independent oracle.
type Started = {event: Str, run_id: Str, selected: List[Str]}
type Finished = {event: Str, run_id: Str, completed: Int, selected: Int, counts: Map[Int]}
type Event = {event: Str, run_id: Str}
type CaseFinished = {case_id: Str, outcome: Str}
type Ledger = {outcomes: Map[Str], count_text: Str, selected: Int, counts: Map[Int]}
const labels = ["passed", "failed", "skipped", "timed_out"]

pure normalized_detail(detail: Str) -> Str {
  # Keep the reference's scrub and 200-Unicode-scalar bound. Python whitespace
  # includes the four information separators beyond the regex Unicode class.
  let scrubbed = rx"(?u)(?<![^\s\x1c-\x1f\x27\x22])/(?:[^/\s\x1c-\x1f\x27\x22]+/)*xsh-test-\d+-\d+-\d+-[^/\s\x1c-\x1f\x27\x22]+".replace(
    detail, with: "<test-dir>",
  )
  let folded = rx"(?u)[\s\x1c-\x1f]+".replace(scrubbed, with: " ").trim()
  (folded.split("") |> take(200) |> join("")).trim()
}

proc load_ledger(path: Path) -> Result[Ledger] {
  let text = path.read_text()?
  let lines = rx"\r\n|[\n\r\x0b\x0c\x1c-\x1e\x{85}\x{2028}\x{2029}]".replace(text, with: "\n").lines()
  fail f"{path} is not a complete run" unless lines.len() >= 2
  let last = lines.len() - 1
  let first_doc = json.decode(lines[0])?
  let last_doc = json.decode(lines[last])?
  fail f"{path} is not a complete run" unless json.get(first_doc, ["event"])?.require(Str)? == "run_started" and json.get(
    last_doc, ["event"],
  )?.require(Str)? == "run_finished"
  let started = first_doc.require(Started)?
  let finished = last_doc.require(Finished)?
  var outcomes: Map[Str] = {}
  var counts: Map[Int] = {}
  for line in lines[1..last] {
    let doc = json.decode(line)?
    let event = doc.require(Event)?
    fail f"{path} mixes native runs" unless event.run_id == started.run_id and event.event in ["case_started", "case_finished"]
    continue when event.event == "case_started"
    let item = doc.require(CaseFinished)?
    fail f"{path} repeats {item.case_id}" when item.case_id in outcomes
    fail f"{path} is not a complete run" unless item.outcome in labels
    let detail = if item.outcome == "passed" {
      ""
    } else {
      normalized_detail(json.get(doc, ["reason", "detail"], "").require(Str)?)
    }
    counts[item.outcome] = (counts.get(item.outcome) ?? 0) + 1
    outcomes[item.case_id] = item.outcome + (if detail != "" { f": {detail}" } else { "" })
  }

  let selected = started.selected |> sort() |> unique-by .
  let counted = [@counts.keys(), @finished.counts.keys()] |> sort() |> unique-by .
  fail f"{path} is not a complete run" unless finished.run_id == started.run_id and selected == outcomes.keys() and finished.completed == outcomes.len() and finished.selected == outcomes.len() and (
    [label for label in counted if (counts.get(label) ?? 0) != (finished.counts.get(label) ?? 0)].len() == 0
  )

  # Maps expose sorted keys. Match the old display's declared JSON order.
  let count_order = json.declared_keys(lines[last], ["counts"])?
  let count_text = [f"{finished.counts[label]} {label}" for label in count_order if finished.counts[label] != 0].join(", ")
  {outcomes: outcomes, count_text: count_text, selected: finished.selected, counts: finished.counts}
}

# Private output only. The Python inventory producer remains the active,
# independent oracle until this preview is qualified and explicitly adopted.
type NativeProvenance = {revision: Str, build: Map[Any], toolchain: Map[Any], environment: Map[Any]}
type ScratchRun = {tmpdir: Str}
type Scratch = {native_run: ScratchRun}
type ScratchProvenance = {environment: Scratch}

proc validate_inventory_provenance(path: Path, revision: Str) -> Result[Any] {
  let raw = json.read(path)?
  let record = raw.require(NativeProvenance)?
  fail f"{path} provenance names another revision" unless record.revision == revision
  fail f"{path} is missing provenance fields" unless ! record.build.is_empty() and ! record.toolchain.is_empty() and ! record.environment.is_empty()
  let scratch = raw.require(ScratchProvenance)?.environment.native_run.tmpdir
  fail "Linux reference requires an absolute environment.native_run.tmpdir" unless scratch.starts_with("/")
  let actual = fp"{scratch}".resolve_lenient()?.display()
  let temporary = p"/tmp".resolve_lenient()?.display()
  fail "Linux reference scratch must be outside /tmp" when actual == temporary or actual.starts_with(temporary + "/")
  raw
}

proc require_inventory_musl(binary: Path) {
  let headers = env ({LC_ALL: "C"}) { captured(["readelf", "-h", "-l", "-d", binary.display()])? }?
  fail f"{binary} is not a static x86-64 ELF" unless "Advanced Micro Devices X86-64" in headers and ! (
    headers.lines() |> any { .trim().starts_with("INTERP ") or "(NEEDED)" in . }
  )
  let symbols = env ({LC_ALL: "C"}) { captured(["nm", "-j", binary.display()])? }?
  let names = symbols.lines()
  fail f"{binary} does not have the musl startup symbols" unless "__init_libc" in names and "__libc_start_main_impl" not in names
}

proc inventory_products(worktree: Path, revision: Str) -> Result[Path] {
  let host = system.uname()?
  fail "linux-x86-64-musl requires a native Linux x86_64 host" unless host.sysname == "Linux" and host.machine == "x86_64"
  fail "invalid revision" unless valid_revision(revision)
  let source = worktree.resolve()?
  let dir = source / f"target/{triple}/verification"
  let xsht = dir / "xsht"
  fail f"expected the {triple} verification artifact at {xsht}" unless xsht.resolve()? == xsht
  let top = captured(["git", "-C", dir.display(), "rev-parse", "--show-toplevel"])?.trim()
  fail f"{source} is not the reference checkout" unless top == source.display()
  let head = captured(["git", "-C", source.display(), "rev-parse", "HEAD"])?.trim()
  fail f"{source} is not at {revision}" unless head == revision
  fail f"{source} has local changes" unless captured(
    ["git", "-C", source.display(), "status", "--porcelain", "--untracked-files=no"],
  )? == ""
  for product in products {
    fail f"{dir / product} is not a regular reference product" unless fs.stat(dir / product, follow_symlinks: false)?.kind == "file"
  }
  require_inventory_musl(xsht)
  require_inventory_musl(dir / "xsh")
  dir
}

proc inventory_preview(worktree: Path, out: Path, revision: Str, events: Path, description: Path) {
  fail f"refusing existing output directory {out}" when out.exists()
  let description_value = validate_inventory_provenance(description, revision)?
  let dir = inventory_products(worktree, revision)?
  let ledger = load_ledger(events)?
  let listed = cd (worktree) {
    captured([(dir / "xsht").display(), "test", "--list-json"])?
  }?
  let ids = json.decode(listed)?.require(List[Str])? |> sort() |> unique-by .
  fail f"{events} does not cover the full native inventory" unless ! ids.is_empty() and ids == ledger.outcomes.keys()
  let tests = "id\toutcome\n" + [f"{id}\t{ledger.outcomes[id]}\n" for id in ids].join("")
  let record = {
    platform: "linux-x86-64-musl",
    revision: revision,
    command: "xsht test --events-jsonl EVENTS (verification profile, from the repository root)",
    events_sha256: hash.sha256(events)?.hex(),
    xsh_sha256: hash.sha256(dir / "xsh")?.hex(),
    xsht_sha256: hash.sha256(dir / "xsht")?.hex(),
    selected: ledger.selected,
    counts: ledger.counts,
    xsh_test_helper_sha256: hash.sha256(dir / "xsh-test-helper")?.hex(),
    provenance: description_value,
    tests_sha256: hash.sha256(bytes.from_text(tests)).hex(),
  }
  let receipt = json.encode(record, pretty: true, ensure_ascii: true)? + "\n"
  # Never create even a private output until selection, provenance, and every
  # product have been checked. Existing canonical paths are not overwritten.
  out.mkdir(parents: false)
  (out / "tests.tsv").write(tests)
  (out / "reference.json").write(receipt)
  print f"zxsh-inventory: linux-x86-64-musl tests.tsv: {ids.len()} rows"
}

proc compare_events(first: Path, second: Path) [fs, error, io] {
  let left = load_ledger(first)?
  let right = load_ledger(second)?
  let keys = [@left.outcomes.keys(), @right.outcomes.keys()] |> sort() |> unique-by .
  var differences = 0
  for key in keys {
    let a = left.outcomes.get(key)
    let b = right.outcomes.get(key)
    if a != b {
      print f"{key}\n  {a ?? "not selected"}\n  {b ?? "not selected"}"
      differences += 1
    }
  }
  print f"zxsh-inventory: {left.outcomes.len()} and {right.outcomes.len()} cases ({right.count_text}), {differences} differ"
  fail "native reference runs differ" unless differences == 0
}

proc compare_ci(runs: Path) {
  let first = runs / "zxsh-reference-first"
  let second = runs / "zxsh-reference-second"
  let first_hash = exact_file(first, "sha256")?
  let second_hash = exact_file(second, "sha256")?
  if first_hash.read_text()? != second_hash.read_text()? { eprint "::warning::the two builds differ" }
  let log = exact_file(second, "second.log")?.read_text()?
  for line in log.split("\n") {
    print $line when rx"^(FAIL|test .* FAILED|.* \.\.\. (FAILED|TIMEOUT))".matches(line)
  }

  compare_events(exact_file(first, "first.jsonl")?, exact_file(second, "second.jsonl")?)?
}

proc inventory_ci(repo: Path, root: Path, runs: Path) {
  let revision = checkout_candidate(repo, root)?
  let first = runs / "zxsh-reference-first"
  checked(["mkdir", "-p", artifact_dir(root).display(), f"{root}/scratch"])
  for product in products {
    checked(["install", "-m", "755", exact_file(first, product)?.display(), f"{artifact_dir(root)}/{product}"])
  }

  checked(["cp", exact_file(first, "first.jsonl")?.display(), f"{root}/first.jsonl"])
  inventory(repo, revision, root, "first")
}

proc enable_userns() {
  if p"/proc/sys/kernel/apparmor_restrict_unprivileged_userns".exists() {
    checked(["sudo", "sysctl", "-w", "kernel.apparmor_restrict_unprivileged_userns=0"])
  }
}

proc native_ci(revision: Str, root: Path, name: Str, hashes: Path) {
  enable_userns()
  native_run(revision, root, name)
  let rows = [f"{hash.sha256(artifact_dir(root) / product)?.hex()}  {product}" for product in products]
  hashes.write_lines(rows)
  print rows.join("\n")
}

proc unmeasured_ci(repo: Path, root: Path) [fs, process, error, io] {
  enable_userns()
  let work = root / "bpoz"
  checked(["cp", "-a", repo.display(), work.display()])
  let revision = json.decode((work / "apps/zxsh/compat/candidate.json").read_text()?)?.require(Candidate)?.revision
  fail "invalid candidate revision" unless valid_revision(revision)
  let pins_file = work / "apps/zxsh/compat/pins.json"
  let pins = json.decode(pins_file.read_text()?)?.require_exact(Pins)?
  pins_file.write(json.encode({foundation: pins.foundation, target: revision}, pretty: true)? + "\n")
  let manifest = work / f"apps/zxsh/compat/inventory/linux-x86-64-musl/{revision}/reference.json"
  let oracle = work / f".work/tmp/xsh-oracle/zxsh-reference-{hash.sha256(manifest)?.hex()}"
  cd (work) {
    checked(
      [
        "./zig",
        "build",
        "zxsh-build",
        "-Dtarget=x86_64-linux-musl",
        "-Doptimize=ReleaseSafe",
        "-Dzxsh-native-tests=true",
        "--prefix",
        f"{work}/.work/unmeasured",
      ],
    )
  }
  checked(["mkdir", "-p", oracle.parent().display()])
  checked(["git", "clone", "--quiet", origin, oracle.display()])
  checked(["git", "-C", oracle.display(), "checkout", "--quiet", "--detach", revision])
  let binary_dir = oracle / f"target/{triple}/verification"
  checked(["mkdir", "-p", binary_dir.display()])
  for product in products { checked(["cp", f"{artifact_dir(root)}/{product}", binary_dir.display()]) }
  let lock = (oracle / "dev/images.lock").read_text()?.split("\n")
  fail "invalid unmeasured fixture image" unless lock.len() >= 2 and lock[1] == hash.sha256(oracle / "Dockerfile.test")?.hex()
  let fixture = f"zxsh-unmeasured-{process.current_pid()?}"
  fixture_start(work, lock[0], fixture, work, true)
  defer { fixture_remove(fixture) }
  install_openssl(fixture)
  checked(["sudo", "chown", "-R", "1000:1000", work.display()])
  let socket_gid = fs.stat(p"/var/run/docker.sock")?.gid
  let selection = collect {
    for name in unmeasured {
      yield "--native-only"
      yield f"core/tests/test-{name}.xsh"
    }
  }
  let command = [
    "sudo",
    "setpriv",
    "--reuid",
    "1000",
    "--regid",
    "1000",
    "--groups",
    f"1000,{socket_gid}",
    "env",
    f"XSH_REPO={oracle}",
    f"ZXSH_PARITY_FIXTURE_CONTAINER={fixture}",
    "sh",
    "scripts/zxsh-parity-gate.sh",
    "--native",
    ".work/unmeasured/bin/zxsht",
    @selection,
  ]
  let log_path = root / "unmeasured.log"
  log_path.write("")
  let plan = process.command_argv(
    command[0],
    command,
    cwd: work,
    stdout: log_path,
    stderr: log_path,
    stdout_append: true,
    stderr_append: true,
  )
  let _ = process.run(plan)?
  let log = log_path.read_text()?
  print $log
  fail "a case differs from the reference" unless rx"(?m) 0 differ, 0 in rejected files, 0 missing, 0 extra, 0 spurious$".matches(
    log,
  )
  fail "this machine leaves cases unmeasured too" unless "zxsh-parity: native cases needing environment: 0" in log.split(
    "\n",
  )
}

# No external inputs needed for this fast structural contract.
proc self_check() [error, io] {
  assert valid_revision("b29303014216eda9e3ec3625f37d1b89d9003c34")
  assert ! valid_revision("main") and ! valid_revision("B29303014216eda9e3ec3625f37d1b89d9003c34")
  assert valid_run("first") and ! valid_run("../first")
  assert ipv6_options(false) == []
  assert ipv6_options(true).len() == 4
  assert products == ["xsh", "xsht", "xsh-test-helper"] and unmeasured.len() == 9
  assert docker_arguments(p"/srv/zxsh-reference", readonly: true)[7] == "/srv/zxsh-reference:/srv/zxsh-reference:ro"
  print "zxsh-reference: structural self-check passed"
}

proc main() [fs, process, env, time, error, io] {
  let argv = args
  if argv == ["self-check"] {
    self_check()?
  } else {
    fail "usage: zxsh-reference.xsh COMMAND REPOSITORY ROOT [REVISION NAME ...]" unless argv.len() >= 3
    let action = argv[0]
    let repo = fp"{argv[1]}"
    let root = root_path(argv[2])?
    match action {
      "prepare" => {
        let revision = checkout_candidate(repo, root)?
        let env_file = fp"{e"GITHUB_ENV"?}"
        env_file.write(env_file.read_text()? + f"REVISION={revision}\n")?
      }
      "make-room" => make_room(root)?
      "build" => {
        fail "build requires REVISION" unless argv.len() == 4
        build_reference(argv[3], root)?
      }
      "build-ci" => {
        fail "build-ci requires REVISION" unless argv.len() == 4
        build_reference(argv[3], root)
        prune_build(root)?
      }
      "native-ci" => {
        fail "native-ci requires REVISION NAME HASHES" unless argv.len() == 6
        native_ci(argv[3], root, argv[4], fp"{argv[5]}")?
      }
      "native-inner" => {
        fail "native-inner requires NAME" unless argv.len() == 4
        native_inner(root, argv[3])?
      }
      "run" => {
        fail "run requires REVISION NAME" unless argv.len() == 5
        native_run(argv[3], root, argv[4])?
      }
      "provenance" => {
        fail "provenance requires REVISION NAME" unless argv.len() == 5
        print (provenance(argv[3], root, argv[4])?)
      }
      "inventory-preview" => {
        fail "inventory-preview requires an XSH checkout, new output directory, REVISION EVENTS PROVENANCE" unless argv.len() == 6
        inventory_preview(repo, root, argv[3], fp"{argv[4]}", fp"{argv[5]}")
      }
      "inventory" => {
        fail "inventory requires REVISION NAME" unless argv.len() == 5
        inventory(repo, argv[3], root, argv[4])?
      }
      "compare" => {
        fail "compare requires FIRST SECOND" unless argv.len() == 5
        compare_events(fp"{argv[3]}", fp"{argv[4]}")?
      }
      "compare-ci" => {
        fail "compare-ci requires RUNS" unless argv.len() == 4
        compare_ci(fp"{argv[3]}")?
      }
      "inventory-ci" => {
        fail "inventory-ci requires RUNS" unless argv.len() == 4
        inventory_ci(repo, root, fp"{argv[3]}")?
      }
      "unmeasured-ci" => unmeasured_ci(repo, root)?
      else => fail f"unknown reference command: {action}"
    }
  }
}

main()
