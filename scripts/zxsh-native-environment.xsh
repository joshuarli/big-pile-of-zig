##! Check a trusted executor's normalized native environment receipt.
##! Does not collect evidence or qualify a product.

enum Reason: Str {
  InvalidPolicy = "invalid_policy",
  InvalidObservationSchema = "invalid_observation_schema",
  ExecutorIdentityMismatch = "executor_identity_mismatch",
  ReferenceCaseSetOrImageMismatch = "reference_case_set_or_image_mismatch",
  UnsupportedPlatformOrNonstockLaunch = "unsupported_platform_or_nonstock_launch",
  EffectiveEnvironmentNotReviewed = "effective_environment_not_reviewed",
  FixtureIdentityMismatch = "fixture_identity_mismatch",
  FilesystemCapabilityMissing = "filesystem_capability_missing",
  DeterministicCalendarFixtureMissing = "deterministic_calendar_fixture_missing",
  UnreadableOrMalformedReceipt = "unreadable_or_malformed_receipt",
}
enum CapabilityId: Str { WideChain = "wide_chain", RootedChain = "rooted_chain", ProcfdChain = "procfd_chain" }
enum Classification: Str { Admitted = "admitted", EnvironmentAdmissionFailure = "environment_admission_failure" }

enum PolicySchema: Str { PolicyV1 = "bpoz.zxsh.native-environment-policy.v1" }
enum ObservationSchema: Str { ObservationV1 = "bpoz.zxsh.native-environment-observed.v1" }
enum ReportSchema: Str { ReportV1 = "bpoz.zxsh.native-environment-admission.v1" }
enum HostSystem: Str { Linux = "Linux" }
enum Machine: Str { X86_64 = "x86_64" }

type ExecutionContext = {
  kernel_release: Str,
  kernel_build: Str,
  effective_confinement_sha256: Str,
  filesystem: Str,
}

type Identity = {
  run: Int,
  attempt: Int,
  job: Int,
  runner: Int,
  driver: Str,
  tree: Str,
  fixture: Str,
  scratch: Str,
  mount: Str,
}

## Boundary record: schema strings are decoded separately to preserve a
## specific typed rejection instead of collapsing an unknown enum into a
## generic malformed-record error.
type WirePolicy = {
  schema: Str,
  reference: Str,
  case_set: Str,
  image: Str,
  calendar_fixture: Str?,
  contexts: List[ExecutionContext],
}

type Capability = {id: CapabilityId, depth: Int, errno: Int?}

type FilesystemWitness = {id: Identity, evidence_sha256: Str, capabilities: List[Capability]}
type CalendarWitness = {id: Identity, evidence_sha256: Str, fixture_sha256: Str, controls_passed: Bool}

## Boundary record: schema and platform strings are decoded separately so
## unknown values receive their specific typed rejection.
type WireObserved = {
  schema: Str,
  id: Identity,
  reference: Str,
  case_set: Str,
  image: Str,
  system: Str,
  machine: Str,
  context: ExecutionContext,
  stock_launch: Bool,
  uid: Int,
  gid: Int,
  groups: List[Int],
  umask: Str,
  filesystem: FilesystemWitness?,
  calendar: CalendarWitness?,
}

pure hex40(value: Str) -> Bool { rx"^[0-9a-f]{40}$".matches(value) }
pure hex64(value: Str) -> Bool { rx"^[0-9a-f]{64}$".matches(value) }

# docs/commands.md requires this suite's writable scratch outside /tmp
# because the pinned consolidation-prepare fixture rejects artifacts there.
# Lexical validation is not a replacement for the trusted producer's actual
# canonical path and mount binding.
pure valid_scratch(path: Str) -> Bool {
  let parts = path.split("/")
  path.starts_with("/") and path != "/tmp" and ! path.starts_with("/tmp/")
    and "\0" not in path and parts.len() > 1
    and [part for part in parts[1..parts.len()] if part in ["", ".", ".."]].is_empty()
}

pure valid_identity(id: Identity) -> Bool {
  id.run > 0 and id.attempt > 0 and id.job > 0 and id.runner > 0
    and hex40(id.driver) and hex40(id.tree) and hex64(id.fixture)
    and valid_scratch(id.scratch) and hex64(id.mount)
}

pure valid_context(context: ExecutionContext) -> Bool {
  context.kernel_release != "" and context.kernel_build != "" and context.filesystem != ""
    and hex64(context.effective_confinement_sha256)
}

pure valid_policy(policy: WirePolicy) -> Bool {
  policy.schema.require(PolicySchema) is Ok(_) and hex40(policy.reference)
    and hex64(policy.case_set) and rx"^[-./:a-zA-Z0-9]+@sha256:[0-9a-f]{64}$".matches(policy.image)
    and (policy.calendar_fixture == null or hex64(policy.calendar_fixture))
    and [context for context in policy.contexts if ! valid_context(context)].is_empty()
}

pure has_depth(rows: List[Capability], id: CapabilityId, depth: Int) -> Bool {
  let found = [row for row in rows if row.id == id]
  found.len() == 1 and found[0].depth == depth and found[0].errno == null
}

pure reasons(policy: WirePolicy, live: Identity, seen: WireObserved) -> List[Reason] {
  var result = []
  if ! valid_policy(policy) { result = [@result, InvalidPolicy] }
  if seen.schema.require(ObservationSchema) is Err(_) {
    result = [@result, InvalidObservationSchema]
  }
  if ! valid_identity(live) or live != seen.id { result = [@result, ExecutorIdentityMismatch] }
  if seen.reference != policy.reference or seen.case_set != policy.case_set or seen.image != policy.image {
    result = [@result, ReferenceCaseSetOrImageMismatch]
  }
  if seen.system.require(HostSystem) is Err(_) or seen.machine.require(Machine) is Err(_) or ! seen.stock_launch {
    result = [@result, UnsupportedPlatformOrNonstockLaunch]
  }
  if ! valid_context(seen.context) or !(seen.context in policy.contexts) {
    result = [@result, EffectiveEnvironmentNotReviewed]
  }
  if seen.uid != 1000 or seen.gid != 1000 or seen.groups != [1000] or seen.umask != "0022" {
    result = [@result, FixtureIdentityMismatch]
  }
  if let fs_witness = seen.filesystem {
    if fs_witness.id != live or ! hex64(fs_witness.evidence_sha256) or fs_witness.capabilities.len() != 3
      or ! has_depth(fs_witness.capabilities, .WideChain, 52)
      or ! has_depth(fs_witness.capabilities, .RootedChain, 5000)
      or ! has_depth(fs_witness.capabilities, .ProcfdChain, 32768) {
      result = [@result, FilesystemCapabilityMissing]
    }
  } else { result = [@result, FilesystemCapabilityMissing] }
  if let calendar = seen.calendar {
    if calendar.id != live or ! hex64(calendar.evidence_sha256) or policy.calendar_fixture == null
      or calendar.fixture_sha256 != policy.calendar_fixture or ! calendar.controls_passed {
      result = [@result, DeterministicCalendarFixtureMissing]
    }
  } else { result = [@result, DeterministicCalendarFixtureMissing] }
  result
}

type Checked = {policy_sha256: Str, live_sha256: Str, observed_sha256: Str, reasons: List[Reason]}

pure digest(value: Str) -> Str { hash.sha256(bytes.from_text(value)).hex() }

proc check() -> Result[Checked, Error] {
  guard args.len() == 3 else { return Err(error.failure("expected POLICY LIVE OBSERVED")) }
  let raw_policy = fp"{args[0]}".read_text()?
  let raw_live = fp"{args[1]}".read_text()?
  let raw_observed = fp"{args[2]}".read_text()?
  let policy = json.decode(raw_policy)?.require_exact(WirePolicy)?
  let live = json.decode(raw_live)?.require_exact(Identity)?
  let seen = json.decode(raw_observed)?.require_exact(WireObserved)?
  Ok({
    policy_sha256: digest(raw_policy),
    live_sha256: digest(raw_live),
    observed_sha256: digest(raw_observed),
    reasons: reasons(policy, live, seen),
  })
}

type InputHashes = {policy: Str, live: Str, observed: Str}
type AdmissionReport = {
  schema: ReportSchema,
  admitted: Bool,
  classification: Classification,
  reasons: List[Reason],
  input_sha256: InputHashes?,
}

proc report() -> Result[Int, Error] {
  let checked = check()
  let rejected = if let Ok(result) = checked {
    result.reasons
  } else { [UnreadableOrMalformedReceipt] }
  let admitted = rejected.is_empty()
  let output = AdmissionReport(
    schema: ReportV1,
    admitted:,
    classification: if admitted { Admitted } else { EnvironmentAdmissionFailure },
    reasons: rejected,
    input_sha256: if let Ok(result) = checked {
      {policy: result.policy_sha256, live: result.live_sha256, observed: result.observed_sha256}
    } else { null },
  )
  print (json.encode(output)?)
  Ok(if admitted { 0 } else { 2 })
}

exit report()?
