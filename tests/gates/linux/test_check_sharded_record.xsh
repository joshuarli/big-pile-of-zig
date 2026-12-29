##! Exercise the actual structured shard validator; logs are presentation only.
##! Build the current registry inventory independently of validation.

const revision = "0123456789abcdef0123456789abcdef01234567"
const target = "x86_64-linux.7.2.9...7.2.9-musl"
const test_shards = ["tests-compress", "tests-system", "tests-network"]
const fixed = {
  ["tests-compress"]: "test-component",
  ["tests-system"]: "test-xsh-contract",
  ["tests-network"]: "fuzz-http",
}
const shards = {
  ["isolation-m0"]: ["isolation", "M0"],
  ["m1"]: ["M1"],
  ["m2"]: ["M2"],
  ["m3"]: ["M3"],
  ["m4"]: ["M4"],
  ["offline-checkout"]: ["offline-checkout"],
  ["offline-relocated"]: ["offline-relocated"],
  ["tests-compress"]: ["tests-compress"],
  ["tests-system"]: ["tests-system"],
  ["tests-network"]: ["tests-network"],
}
const receipt_name = "tests-compress/execution/tests-compress.json"

proc require(condition: Bool, message: Str) {
  guard condition else { return Err(error.failure(message)) }
  Ok(())
}

proc object(path: Path) -> Result[Map[Any], Error] {
  json.decode(path.read_text()?)?.require()
}

proc write(path: Path, value: Any) {
  path.write(json.encode(value)?)
}

pure field(row: Map[Any], key: Str) -> Result[Str, Error] {
  row.get(key)?.require()
}

pure objects(row: Map[Any], key: Str) -> Result[List[Map[Any]], Error] {
  let values = row.get(key)?.require(List[Any])?
  Ok([value.require(Map[Any])? for value in values])
}

pure references(row: Map[Any]) -> Result[List[Any], Error] {
  row.get("runs")?.require()
}

proc units(repository: Path) -> Result[List[Str], Error] {
  var modules: Map[Int] = {["stdx"]: 1}
  for row in csv.read(repository / "tests/xsh-contract/registry.tsv", headers: false, delimiter: "\t")?.require(List[List[Str]])? {
    if row.len() >= 7 and row[5] == "behavior" and row[6] == "required" and row[2] != "-" {
      modules = modules.set(row[2], 1)
    }
  }

  Ok([f"test-unit-{name}" for name in modules.keys()])
}

proc build_fixture(destination: Path, required: List[Str]) {
  for shard in shards.keys() {
    let directory = destination / shard
    (directory / "logs").mkdir()
    let profiles = shards.get(shard)?
    let entries = collect {
      for profile in profiles {
        let base: Map[Any] = {
          ["profile"]: profile,
          ["execution"]: "native",
          ["status"]: "pass",
          ["detail"]: f"exit 0; see logs/{profile}.log",
        }
        yield if shard in test_shards { base.set("receipt_invocation", f"fixture:{shard}") } else { base }
      }
    }
    let counts = {
      native: profiles.len(),
      emulated: 0,
      cross_compiled: 0,
      pass: profiles.len(),
      fail: 0,
      skip: 0,
      unavailable: 0,
    }
    write(
      directory / "results.json",
      {
        revision: revision,
        host: "Linux x86_64",
        target: target,
        compiler: "0.17.1",
        execution: "native",
        capabilities: {},
        counts: counts,
        profiles: entries,
      },
    )
  }

  for shard_index in range(0, test_shards.len()) {
    let shard = test_shards[shard_index]
    let names = [
      fixed.get(shard)?,
      @[required[i] for i in range(0, required.len()) if i % test_shards.len() == shard_index],
    ]
    let runs = [
      {
        id: i,
        name: "run " + names[i],
        kind: if names[i] == "fuzz-http" { "driver" } else { "test" },
        disposition: "accepted",
        cached: false,
      }
      for i in range(0, names.len())
    ]
    let lanes = [
      {name: names[i], runs: if i == 0 and names.len() > 1 { [i, 1] } else { [i] }}
      for i in range(0, names.len())
    ]
    let directory = destination / shard
    let log = [name + " success\n+- run test success 1ms\n" for name in names].join(separator: "")
    (directory / "logs" / (shard + ".log")).write(log)
    (directory / "execution").mkdir()
    write(
      directory / "execution" / (shard + ".json"),
      {
        schema: "bpoz.linux.test-execution.v1",
        revision: revision,
        target: target,
        profile: shard,
        invocation: f"fixture:{shard}",
        lanes: lanes,
        runs: runs,
      },
    )
  }

  Ok(())
}

pure replace_first(rows: List[Map[Any]], row: Map[Any]) -> List[Map[Any]] {
  [row, @rows[1..rows.len()]]
}

pure remove_lane(document: Map[Any], name: Str) -> Result[Map[Any], Error] {
  let old_lanes = objects(document, "lanes")?
  let lanes = [lane for lane in old_lanes if field(lane, "name")? != name]
  guard lanes.len() + 1 == old_lanes.len() else { return Err(error.failure(f"missing fixture lane {name}")) }
  let old_runs = objects(document, "runs")?
  var used: Map[Int] = {}
  for lane in lanes {
    for value in references(lane)? {
      let index = value.require(Int)?
      used = used.set(f"{index}", 1)
    }
  }

  var remap: Map[Int] = {}
  var runs: List[Map[Any]] = []
  for index in range(0, old_runs.len()) {
    if f"{index}" in used.keys() {
      remap = remap.set(f"{index}", runs.len())
      runs += [old_runs[index].set("id", runs.len())]
    }
  }

  let adjusted = [
    lane.set("runs", [remap.get(f"{value.require(Int)?}")? for value in references(lane)?])
    for lane in lanes
  ]
  Ok(document.set("lanes", adjusted).set("runs", runs))
}

pure set_target(document: Map[Any], value: Any) -> Map[Any] {
  document.set("target", value)
}

proc add_foreign_lane(destination: Path, name: Str) {
  let receipt = destination / "tests-system/execution/tests-system.json"
  let document = object(receipt)?
  let runs = objects(document, "runs")?
  let lanes = objects(document, "lanes")?
  let next = runs.len()
  let run_value: Map[Any] = {
    ["id"]: next,
    ["name"]: "run " + name,
    ["kind"]: "test",
    ["disposition"]: "accepted",
    ["cached"]: false,
  }
  let lane: Map[Any] = {["name"]: name, ["runs"]: [next]}
  write(receipt, document.set("runs", [@runs, run_value]).set("lanes", [@lanes, lane]))
}

proc mutate(destination: Path, id: Str, unit: Str) {
  let receipt = destination / receipt_name
  let log = destination / "tests-compress/logs/tests-compress.log"
  match id {
    "valid" | "wrong-architecture" | "unknown-arch" => return Ok(())
    "missing-profile" => return (destination / "offline-relocated").remove()
    "missing-receipt" => return receipt.unlink()
    "truncated-receipt" => return receipt.write("{")
    "duplicate-key" => return receipt.write(
      receipt.read_text()?.replace("\"schema\":", with: "\"schema\":\"wrong\", \"schema\":"),
    )
    "stray-receipt" => {
      let _ = fs.copy_file(receipt, receipt.parent() / "stray.json")?
      return Ok(())
    }
    "hidden-receipt" => {
      let _ = fs.copy_file(receipt, receipt.parent() / ".rogue.json")?
      return Ok(())
    }
    "hidden-shard" => return (destination / "m1").rename(to: destination / ".m1")
    "stray-no-record" => {
      (destination / "rogue/logs").mkdir()
      return (destination / "rogue/logs/tests-extra.log").write("test-component success\n")
    }
    "presentation-only" => return log.write(
      "arbitrary presentation replacement\ntest-unit-false success\ntest-unit-false success\n",
    )
    "directory-at-log" => {
      log.unlink()
      return log.mkdir()
    }
    "missing-log" => return log.unlink()
    "duplicate-profile" => {
      let path = destination / "m2/results.json"
      let data = object(path)?
      let profiles = objects(data, "profiles")?
      let counts = data.get("counts")?.require(Map[Any])?
      let extra: Map[Any] = {["profile"]: "M1", ["execution"]: "native", ["status"]: "pass", ["detail"]: "duplicate"}
      return write(path, data.set("profiles", [@profiles, extra]).set("counts", counts.set("native", 2).set("pass", 2)))
    }
    "combined-shard" => {
      let merged = destination / "isolation-m0-tests-network"
      (destination / "isolation-m0").rename(to: merged)
      let network = destination / "tests-network"
      (network / "execution").rename(to: merged / "execution")
      for item in (network / "logs").glob("*")? { item.rename(to: merged / "logs" / item.name()) }
      let path = merged / "results.json"
      let data = object(path)?
      let network_data = object(network / "results.json")?
      let counts = data.get("counts")?.require(Map[Any])?
      let profiles = [@objects(data, "profiles")?, @objects(network_data, "profiles")?]
      write(path, data.set("profiles", profiles).set("counts", counts.set("native", 3).set("pass", 3)))
      return network.remove()
    }
    "inventory-count2" => return add_foreign_lane(destination, unit)
    "inventory-extra" => return add_foreign_lane(destination, "unexpected")
    else => {}
  }

  let data = object(receipt)?
  let runs = objects(data, "runs")?
  let lanes = objects(data, "lanes")?
  let changed = match id {
    "duplicate-module" => {
      let found = [lane for lane in lanes if field(lane, "name")? == unit]
      require(found.len() == 1, "first registry module not in expected shard")
      data.set("lanes", [@lanes, found[0]])
    },
    "missing-module" => remove_lane(data, unit)?,
    "missing-fixed" => remove_lane(data, "test-component")?,
    "empty-lane" => data.set(
      "runs",
      [
        if i in references(lanes[0])? { runs[i].set("kind", "command") } else { runs[i] }
        for i in range(0, runs.len())
      ],
    ),
    "stale-revision" => data.set("revision", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"),
    "stale-invocation" => data.set("invocation", "wrong"),
    "wrong-profile" => data.set("profile", "tests-network"),
    "cached" => data.set("runs", replace_first(runs, runs[0].set("cached", true))),
    "failed" => data.set("runs", replace_first(runs, runs[0].set("disposition", "failure"))),
    "duplicate-run" => data.set("runs", [@runs, runs[0]]),
    "missing-run" => data.set("lanes", replace_first(lanes, lanes[0].set("runs", [@references(lanes[0])?, 999]))),
    "duplicate-reference" => data.set("lanes", replace_first(lanes, lanes[0].set("runs", [@references(lanes[0])?, 0]))),
    "unexpected-lane" => data.set("lanes", replace_first(lanes, lanes[0].set("name", "fake"))),
    "unreferenced-run" => data.set("runs", [@runs, runs[0].set("id", runs.len())]),
    "stray-log" => {
      let lines = log.read_text()?.split("\n")
      log.write(lines[2..lines.len()].join(separator: "\n"))
      (destination / "m2/logs/tests-stray.log").write(lines[0..2].join(separator: "\n") + "\n")
      remove_lane(data, "test-component")?
    },
    "bool-run-id" => data.set("runs", replace_first(runs, runs[0].set("id", false))),
    "float-run-id" => data.set("runs", replace_first(runs, runs[0].set("id", 0.0))),
    "integer-cached" => data.set("runs", replace_first(runs, runs[0].set("cached", 0))),
    "bool-reference" => data.set("lanes", replace_first(lanes, lanes[0].set("runs", [@references(lanes[0])?, true]))),
    "float-reference" => data.set("lanes", replace_first(lanes, lanes[0].set("runs", [@references(lanes[0])?, 0.0]))),
    "driver-not-test" => data.set("runs", [row.set("kind", "driver") for row in runs]),
    "empty-graph" => data.set("runs", []),
    "unknown-receipt-field" => data.set("extra", true),
    "non-string-target" => {
      let path = destination / "tests-compress/results.json"
      write(path, set_target(object(path)?, null))
      set_target(data, null)
    },
    else => { return Err(error.failure(f"unknown sharded fixture {id}")) },
  }
  write(receipt, changed)
  Ok(())
}

type Outcome = {status: Int, stdout: Str, stderr: Str}

proc invoke(
  runtime: Path,
  checker: Path,
  argv: List[Str],
  cwd: Path,
  scratch_path: Path,
  arch: Str,
  inherited: Str,
) -> Result[Outcome, Error] {
  let stdout = scratch_path / "stdout"
  let stderr = scratch_path / "stderr"
  let status = process.run(
    process.command_argv(
      runtime,
      [runtime, checker, "--", @argv],
      cwd:,
      env: {QUALIFICATION_ARCH: arch, EXPECTED_REVISION: inherited},
      stdout:,
      stderr:,
      timeout: 30s,
    ),
  )?
  Ok(
    Outcome(
      status: status.shell_code()?,
      stdout: stdout.read_text()?,
      stderr: stderr.read_text()?.replace(scratch_path.display(), with: "{root}").replace(
        f"usage: {checker} ",
        with: "usage: CHECKER ",
      ),
    ),
  )
}

proc replay(row: Map[Any], runtime: Path, checker: Path, baseline: Path, scratch_path: Path, first_required: Str) {
  let id = field(row, "id")?
  let destination = scratch_path / id
  let argv = if id.starts_with("cli-") {
    [value.replace("{root}", with: scratch_path.display()) for value in row.get("argv")?.require(List[Str])?]
  } else {
    if id == "empty" {
      destination.mkdir()
    } else if id != "absent" {
      let _ = fs.copy_tree(baseline, destination)?
      mutate(destination, id, first_required)
    }

    [destination.display(), revision]
  }
  let actual = invoke(
    runtime,
    checker,
    argv,
    scratch_path,
    scratch_path,
    field(row, "arch")?,
    field(row, "env_revision")?,
  )?
  let expected = row.get("expected")?.require(Map[Any])?
  let expected_status = expected.get("status")?.require(Int)?
  let expected_out = field(expected, "stdout")?
  let expected_err = field(expected, "stderr")?.replace("{unit}", with: first_required)
  let matches = if field(expected, "mode")? == "detail" {
    actual.stderr.starts_with(expected_err) and ! actual.stderr[expected_err.byte_len()..actual.stderr.byte_len()].trim()
      .is_empty()
  } else {
    actual.stderr == expected_err
  }
  require(
    actual.status == expected_status and actual.stdout == expected_out and matches,
    f"{id}: expected {expected_status} {expected_out}{expected_err}; got {actual.status} {actual.stdout}{actual.stderr}",
  )
  print (json.encode({id: id, status: actual.status, stdout: actual.stdout, stderr: actual.stderr})?)
  Ok(())
}

proc actual_artifacts(runtime: Path, checker: Path, scratch_path: Path, artifact_root: Path, pin: Str) {
  for arch in ["amd64", "arm64"] {
    let destination = scratch_path / f"actual-{arch}"
    let _ = fs.copy_tree(artifact_root / f"qualification-shards-{arch}", destination)?
    let count = destination.glob("*/results.json")?.len()
    let receipts = destination.glob("*/execution/*.json")?
    require(count > 0 and ! receipts.is_empty(), "actual shard artifact is incomplete")
    let receipt = receipts[0]
    let expected_reject = f"check-sharded-record: unexecuted or malformed run in {receipt}\n".replace(
      scratch_path.display(),
      with: "{root}",
    )
    let expected_pass = f"check-sharded-record: {count} shards passed with every required profile and test lane exactly once\n"
    for phase in ["pristine", "replaced-presentation", "cached-run-refusal"] {
      match phase {
        "replaced-presentation" => {
          for log in destination.glob("*/logs/tests-*.log")? {
            log.write(
              b"arbitrary presentation only\ntest-unit-false success\ntest-unit-false success\n\xff invalid UTF8 does not affect proof\n",
            )
          }
        }
        "cached-run-refusal" => {
          let document = object(receipt)?
          let runs = objects(document, "runs")?
          write(receipt, document.set("runs", replace_first(runs, runs[0].set("cached", true))))
        }
        else => {}
      }

      let actual = invoke(runtime, checker, [destination.display(), pin], scratch_path, scratch_path, arch, "")?
      let good = if phase == "cached-run-refusal" {
        actual.status == 1 and actual.stdout.is_empty() and actual.stderr == expected_reject
      } else {
        actual.status == 0 and actual.stderr.is_empty() and actual.stdout == expected_pass
      }
      require(good, f"actual {arch}/{phase}: {actual.stdout}{actual.stderr}")
      print (json.encode(
        {id: f"actual-native-{phase}", arch: arch, status: actual.status, stdout: actual.stdout, stderr: actual.stderr},
      )?)
    }
  }

  print "test-check-sharded-record: 6/6 actual native artifact controls"
  Ok(())
}

proc check() {
  guard args.len() in [0, 2] else {
    return Err(error.failure("usage: test_check_sharded_record.xsh [ARTIFACT-ROOT REVISION]"))
  }
  let here = process.script_path()?.resolve()?.parent()
  let repository = here.parent().parent().parent()
  let runtime = p"/proc/self/exe".resolve()?
  let checker = here / "check_sharded_record.xsh"
  let scratch = fs.tempdir()?
  defer { scratch.close() }
  let scratch_path = scratch.host_path()?
  let required = units(repository)?
  let baseline = scratch_path / "valid-base"
  build_fixture(baseline, required)
  var ids: Map[Int] = {}
  for line in (here / "test_check_sharded_record_cases.jsonl").read_text()?.split("\n") {
    continue when line.is_empty()
    let row = json.decode(line)?.require(Map[Any])?
    let id = field(row, "id")?
    require(id not in ids.keys(), f"duplicate fixture ID {id}")
    ids = ids.set(id, 1)
    replay(row, runtime, checker, baseline, scratch_path, required[0])
  }

  require(ids.keys().len() == 53, "frozen 51-case and 2 additive inventory controls changed")
  print "test-check-sharded-record: 51/51 historical CLI and receipt controls; 2/2 additive cross-shard inventory controls"
  if args.len() == 2 { actual_artifacts(runtime, checker, scratch_path, fp"{args[0]}".resolve()?, args[1]) }
  Ok(())
}

match check() {
  Ok(_) => exit 0
  Err(failure) => {
    eprint $failure.message
    exit 1
  }
}
