##! Offline CLI controls; no real host, fixture launch, capability probe, or admission.
##! Run with the independently pinned Rust XSH.

type Harness = {runtime: Path, helper: Path, scratch: Path, policy: Str, live: Str, observed: Str}
type Hashes = {policy: Str, live: Str, observed: Str}
type Capability = {id: Str, depth: Int, errno: Int?}
type Report = {schema: Str, admitted: Bool, classification: Str, reasons: List[Str], input_sha256: Hashes?}

pure digest(value: Str) -> Str { hash.sha256(bytes.from_text(value)).hex() }

proc control(
  harness: Harness,
  id: Str,
  expected: List[Str],
  policy: Str? = null,
  live: Str? = null,
  observed: Str? = null,
) {
  let raw_policy = policy ?? harness.policy
  let raw_live = live ?? harness.live
  let raw_observed = observed ?? harness.observed
  let p = harness.scratch / "policy.json"
  let l = harness.scratch / "live.json"
  let o = harness.scratch / "observed.json"
  let stdout = harness.scratch / "stdout"
  let stderr = harness.scratch / "stderr"
  p.write(raw_policy)
  l.write(raw_live)
  o.write(raw_observed)
  let status = process.run(
    process.command_argv(harness.runtime, [harness.runtime, harness.helper, "--", p, l, o], stdout:, stderr:),
  )?
  let actual = stdout.read_text()?
  let report = json.decode(actual)?.require_exact(Report)?
  let admit = expected.is_empty()
  assert status.exited_with(if admit { 0 } else { 2 }), f"{id}: wrong exit code"
  assert stderr.read_text()? == "", f"{id}: unexpected stderr"
  assert report.schema == "bpoz.zxsh.native-environment-admission.v1", id
  assert report.admitted == admit and report.reasons == expected, f"{id}: unexpected report {actual}"
  assert report.classification == (if admit { "admitted" } else { "environment_admission_failure" }), id
  if expected == ["unreadable_or_malformed_receipt"] {
    assert report.input_sha256 == null, id
  } else {
    assert report.input_sha256 == {
      policy: digest(raw_policy),
      live: digest(raw_live),
      observed: digest(raw_observed),
    }, f"{id}: input digest mismatch"
  }
  print (json.encode({id: id, reasons: report.reasons, status: status.shell_code()?})?)
  Ok(())
}

proc check() {
  let runtime = p"/proc/self/exe".resolve()?
  let helper = process.script_path()?.resolve()?.parent() / "zxsh-native-environment.xsh"
  let scratch = fs.tempdir()?
  defer { scratch.close() }
  let ref = "b29303014216eda9e3ec3625f37d1b89d9003c34"
  let case_set = "f5d5c6d88bf21c38c26df5f8f7c2aeadbd6f71e9ce69441bfdc45e620488a56d"
  let image = "oci.17166969.xyz/xsh/test@sha256:b95d844cc19c1534c80a0ee1908537fca29b9f972cf1dce8d36491669491d80f"
  let calendar_source = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
  let fixture_id = "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff"
  let live = {
    run: 1, attempt: 1, job: 2, runner: 3,
    driver: "dddddddddddddddddddddddddddddddddddddddd",
    tree: "eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee",
    fixture: fixture_id,
    scratch: "/srv/bpoz-q/bpoz/.work/tmp",
    mount: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
  }
  let context = {
    kernel_release: "synthetic-kernel",
    kernel_build: "synthetic-build",
    effective_confinement_sha256: "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
    filesystem: "synthetic-fs",
  }
  let policy = {
    schema: "bpoz.zxsh.native-environment-policy.v1",
    reference: ref,
    case_set: case_set,
    image: image,
    calendar_fixture: calendar_source,
    contexts: [context],
  }
  let caps: List[Capability] = [
    {id: "wide_chain", depth: 52, errno: null},
    {id: "rooted_chain", depth: 5000, errno: null},
    {id: "procfd_chain", depth: 32768, errno: null},
  ]
  let fs_witness = {
    id: live,
    evidence_sha256: "1111111111111111111111111111111111111111111111111111111111111111",
    capabilities: caps,
  }
  let calendar = {
    id: live,
    evidence_sha256: "2222222222222222222222222222222222222222222222222222222222222222",
    fixture_sha256: calendar_source,
    controls_passed: true,
  }
  let seen = {
    schema: "bpoz.zxsh.native-environment-observed.v1",
    id: live, reference: ref, case_set: case_set, image: image,
    system: "Linux", machine: "x86_64", context: context, stock_launch: true,
    uid: 1000, gid: 1000, groups: [1000], umask: "0022",
    filesystem: fs_witness, calendar: calendar,
  }
  let harness = Harness(
    runtime:, helper:, scratch: scratch.host_path()?,
    policy: json.encode(policy)?, live: json.encode(live)?, observed: json.encode(seen)?,
  )
  # No real admission. The positive control has an entirely synthetic policy and witnesses.
  control(harness, "synthetic-complete", [])
  control(harness, "wrong-policy-schema", ["invalid_policy"],
    policy: json.encode({...policy, schema: "bad"})?)
  control(harness, "invalid-calendar-hash", ["invalid_policy", "deterministic_calendar_fixture_missing"],
    policy: json.encode({...policy, calendar_fixture: "bad"})?)
  control(harness, "wrong-observation-schema", ["invalid_observation_schema"],
    observed: json.encode({...seen, schema: "bad"})?)
  # Mutate every matching witness, not just one side of the identity comparison.
  # These paths are only synthetic JSON values, never accessed.
  for item in [
    {id: "scratch-root", path: "/"},
    {id: "scratch-relative", path: "relative"},
    {id: "scratch-double-separator", path: "/srv//bpoz"},
    {id: "scratch-dot", path: "/srv/./bpoz"},
    {id: "scratch-dotdot", path: "/srv/bpoz/../other"},
    {id: "scratch-trailing-separator", path: "/srv/bpoz/"},
    {id: "scratch-nul", path: "/srv/\0bpoz"},
    {id: "scratch-tmp-root", path: "/tmp"},
    {id: "scratch-tmp-descendant", path: "/tmp/bpoz"},
    {id: "scratch-other-normal-root", path: "/var/tmp/bpoz"},
  ] {
    let rebound = {...live, scratch: item.path}
    let rebound_seen = {...seen, id: rebound, filesystem: {...fs_witness, id: rebound}, calendar: {...calendar, id: rebound}}
    control(harness, item.id, if item.id == "scratch-other-normal-root" { [] } else { ["executor_identity_mismatch"] },
      live: json.encode(rebound)?, observed: json.encode(rebound_seen)?)
  }
  control(harness, "invalid-witness-digest", ["filesystem_capability_missing"],
    observed: json.encode({...seen, filesystem: {...fs_witness, evidence_sha256: "bad"}})?)
  control(harness, "unreviewed-context", ["effective_environment_not_reviewed"],
    policy: json.encode({...policy, contexts: []})?)
  control(harness, "kernel-drift", ["effective_environment_not_reviewed"],
    observed: json.encode({...seen, context: {...context, kernel_release: "other-kernel"}})?)
  control(harness, "effective-profile-drift", ["effective_environment_not_reviewed"],
    observed: json.encode({...seen, context: {...context, effective_confinement_sha256: fixture_id}})?)
  control(harness, "wrong-fixture", ["executor_identity_mismatch", "filesystem_capability_missing", "deterministic_calendar_fixture_missing"],
    live: json.encode({...live, fixture: calendar_source})?)
  control(harness, "wrong-tree", ["executor_identity_mismatch", "filesystem_capability_missing", "deterministic_calendar_fixture_missing"],
    live: json.encode({...live, tree: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"})?)
  control(harness, "unbound-filesystem-runner", ["filesystem_capability_missing"],
    observed: json.encode({...seen, filesystem: {...fs_witness, id: {...live, runner: 7}}})?)
  control(harness, "unbound-filesystem-mount", ["filesystem_capability_missing"],
    observed: json.encode({...seen, filesystem: {...fs_witness, id: {...live, mount: fixture_id}}})?)
  control(harness, "missing-filesystem-receipt", ["filesystem_capability_missing"],
    observed: json.encode({...seen, filesystem: null})?)
  control(harness, "short-filesystem-depth", ["filesystem_capability_missing"],
    observed: json.encode({...seen, filesystem: {...fs_witness, capabilities: [Capability(id: "wide_chain", depth: 40, errno: 36), caps[1], caps[2]]}})?)
  control(harness, "duplicate-capability", ["filesystem_capability_missing"],
    observed: json.encode({...seen, filesystem: {...fs_witness, capabilities: [caps[0], caps[1], {...caps[2], id: "wide_chain"}]}})?)
  control(harness, "unknown-capability", ["unreadable_or_malformed_receipt"],
    observed: json.encode({...seen, filesystem: {...fs_witness, capabilities: [caps[0], caps[1], {...caps[2], id: "unknown"}]}})?)
  control(harness, "unknown-system", ["unsupported_platform_or_nonstock_launch"],
    observed: json.encode({...seen, system: "wrong-system"})?)
  control(harness, "unknown-machine", ["unsupported_platform_or_nonstock_launch"],
    observed: json.encode({...seen, machine: "wrong-machine"})?)
  control(harness, "nonstock-launch", ["unsupported_platform_or_nonstock_launch"],
    observed: json.encode({...seen, stock_launch: false})?)
  control(harness, "unreviewed-calendar", ["deterministic_calendar_fixture_missing"],
    policy: json.encode({...policy, calendar_fixture: null})?)
  control(harness, "failed-calendar-control", ["deterministic_calendar_fixture_missing"],
    observed: json.encode({...seen, calendar: {...calendar, controls_passed: false}})?)
  control(harness, "wrong-calendar-source", ["deterministic_calendar_fixture_missing"],
    observed: json.encode({...seen, calendar: {...calendar, fixture_sha256: fixture_id}})?)
  control(harness, "unbound-calendar-mount", ["deterministic_calendar_fixture_missing"],
    observed: json.encode({...seen, calendar: {...calendar, id: {...live, mount: fixture_id}}})?)
  control(harness, "wrong-case-set", ["reference_case_set_or_image_mismatch"],
    observed: json.encode({...seen, case_set: fixture_id})?)
  control(harness, "wrong-image", ["reference_case_set_or_image_mismatch"],
    observed: json.encode({...seen, image: "synthetic-image"})?)
  control(harness, "wrong-uid", ["fixture_identity_mismatch"], observed: json.encode({...seen, uid: 1001})?)
  control(harness, "extra-group", ["fixture_identity_mismatch"], observed: json.encode({...seen, groups: [1000, 7]})?)
  control(harness, "malformed-json", ["unreadable_or_malformed_receipt"], observed: "{")
  control(harness, "unknown-field", ["unreadable_or_malformed_receipt"], observed: json.encode({...seen, extra: true})?)
  control(harness, "duplicate-key", ["unreadable_or_malformed_receipt"],
    observed: "{\"schema\":\"duplicate\"," + harness.observed[1..harness.observed.byte_len()])
  print "test-zxsh-native-environment: 40/40 synthetic CLI controls"
  Ok(())
}

match check() {
  Ok(_) => exit 0
  Err(failure) => {
    eprint $failure.message
    exit 1
  }
}
