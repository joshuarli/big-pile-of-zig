##! BPOZ-287/#253 scoped source admission. Read-only coordinator tool.
##! A trusted coordinator selects the exact contract and independently runs
##! the immutable replay; never invoke this from the candidate checkout.
##! No GitHub mutation, status publication, merger, release or lease renewal.

let REPO = "joshuarli/big-pile-of-zig"
let REPO_ID = 1471404024
let REF = "b29303014216eda9e3ec3625f37d1b89d9003c34"
let INVENTORY = "f5d5c6d88bf21c38c26df5f8f7c2aeadbd6f71e9ce69441bfdc45e620488a56d"
let PASSING = "8202142fce9b7e7a78f6aad4220d58d4d74c4c2d00be7c49fcd7e19af9556f6f"
let PATHS = ["apps/zxsh/parity/cases/command-question-words.xsh",
  "apps/zxsh/parity/cases/status-equality.xsh", "apps/zxsh/parity/selection.tsv",
  "apps/zxsh/src/eval.zig", "apps/zxsh/src/parser.zig"]
let EXTRA_KEYS = ["uppercase", "hyphen", "short", "long", "period", "unobserved_valid_token",
  "mixed_unobserved_valid_token", "wrong_fixture", "wrong_runner_pid"]

type Rev = {sha: Str, tree: Str}
type Leaf = {path: Str, before: Str?, after: Str?, before_mode: Str?, after_mode: Str?}
type Artifact = {id: Int, name: Str, sha256: Str, local_file: Str}
type Job = {id: Int, name: Str, conclusion: Str, log_sha: Str?, checkout_marker: Str?}
type Run = {id: Int, attempt: Int, workflow: Int, path: Str, blob: Str, driver: Str,
  conclusion: Str, jobs: List[Job], artifact: Artifact?}
type Claim = {comment: Int, claimant: Str, branch: Str?, summary: Str?, expiry: Str}
type ReviewPin = {identity_sha: Str, scope_sha: Str, verifier_sha: Str, verifier_blob: Str, focused_sha: Str,
  result_sha: Str, extra_sha: Str, hosted_result_sha: Str, hosted_extra_sha: Str,
  hosted_result_member: Str, hosted_extra_member: Str}
type Policy = {schema: Str, approval: Str, base: Rev, head: Rev, merge: Rev, leaves: List[Leaf],
  source: Run, replay: Run?, ci: Run?, fleet: Run?, claim: Claim, review: ReviewPin?}
type LocalLease = {schema: Str, approval: Str, base: Str, head: Str, lock: Str, expires: Str}
type Pair = {base: Rev, head: Rev, merge: Rev}
type Repo = {id: Int, full_name: Str}
type HostedIdentity = {schema: Str, base: Str, head: Str, base_tree: Str, head_tree: Str, driver: Str, original_run: Int, original_job: Int, original_artifact: Int, original_zip_sha256: Str, current_pair_at_observation: Bool, merge_authorized: Bool, strict_release_qualified: Bool}
type Sha = {sha: Str}
type Id = {id: Int}
type RefObj = {object: Sha}
type BaseRef = {sha: Str, ref: Str, repo: Id}
type HeadRef = {sha: Str, repo: Id}
type ArtifactRun = {id: Int, repository_id: Int, head_repository_id: Int, head_sha: Str}
type Rule = {type: Str, parameters: Any?}
type CheckContext = {context: Str, integration_id: Int?}
type SourceRef = {source: Str}
type Counts = {passed: Int, unsupported: Int, differ: Int}
type Products = {base: Map[Str], head: Map[Str]}
type Workflow = {sha: Str, path: Str}
type Label = {name: Str}
type ShowClaim = {claimant: Str, branch: Str?, summary: Str?, expires_at: Str, state: Str}
type ApiCommit = {sha: Str, tree: Sha, parents: List[Sha]}
type ApiPR = {number: Int, state: Str, mergeable: Bool?, merge_commit_sha: Str?,
  base: BaseRef, head: HeadRef}
type TreeEntry = {path: Str, mode: Str, sha: Str, type: Str}
type ApiTree = {sha: Str, truncated: Bool, tree: List[TreeEntry]}
type PullRef = {number: Int, base: RevRef, head: RevRef}
type RevRef = {sha: Str, repo: Id}
type ApiRun = {event: Str, pull_requests: List[PullRef], id: Int, run_attempt: Int, workflow_id: Int, path: Str, head_sha: Str,
  status: Str, conclusion: Str?, repository: Id, head_repository: Id}
type ApiJob = {check_run_url: Str, id: Int, name: Str, run_id: Int, run_attempt: Int, head_sha: Str, status: Str, conclusion: Str?}
type ApiJobs = {total_count: Int, jobs: List[ApiJob]}
type ApiArtifact = {id: Int, name: Str, digest: Str?, expired: Bool, size_in_bytes: Int,
  workflow_run: ArtifactRun}
type FleetTarget = {repository: Str, number: Int}
type FleetShow = {schema: Str, target: FleetTarget, result: Str, live: Bool, mirror_error: Str?, claim: ShowClaim?}
type ClaimComment = {id: Int, body: Str, author_association: Str, issue_url: Str}
type ClaimBody = {schema: Str, claimant: Str, branch: Str?, summary: Str?, expires_at: Str, state: Str}
type RuleSet = {id: Int, enforcement: Str, bypass_actors: List[Any], rules: List[Rule]}
type Required = {strict_required_status_checks_policy: Bool, required_status_checks:List[CheckContext]}
type Check = {id: Int, name: Str, head_sha: Str, status: Str, conclusion: Str?, app: Id}
type Scope = {reference: SourceRef, inventory_sha256: Str, passing_sha256: Str,
  total: Int, protected: Int, changed: Map[Str]}
type Review = {schema: Str, disposition: Str, raw_disposition: Str, strict_release_qualified: Bool, merge_authorized: Bool,
  base: Str, base_tree: Str, head: Str, head_tree: Str, scope_sha256: Str, native_ids: Int, protected: Int,
  unchanged_legacy: Int, native_count: Counts, negative_controls: Int,
  raw_failures: List[Str], products: Products}
type Extra = {original_negative_controls: Int, additional_negative_controls: Int, total_negative_controls: Int,
  negative_controls: Map[Str], strict_release_qualified: Bool, merge_authorized: Bool}
type Config = {policy: Policy, gh: Str, fleet: Path, dir: Path, input: Path, lease: LocalLease}

pure hex40(s: Str) -> Bool { rx"^[0-9a-f]{40}$".matches(s) }
pure hex64(s: Str) -> Bool { rx"^[0-9a-f]{64}$".matches(s) }
pure utc(s: Str) -> Bool { rx"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$".matches(s) }
pure member(s: Str) -> Bool {
  rx"^[a-zA-Z0-9_.-]+(/[a-zA-Z0-9_.-]+)*$".matches(s) and "." not in s.split("/") and ".." not in s.split("/")
}
pure pair_ok(p: Policy, seen: Pair) -> Bool {
  seen.base == p.base and seen.head == p.head and seen.merge == p.merge and p.merge.tree == p.head.tree
}
pure leaf_ok(want: List[Leaf], seen: List[Leaf]) -> Bool {
  want.len() == 5 and seen.len() == 5 and [x for x in PATHS if [w for w in want if w.path == x].len() != 1].is_empty()
  and [w for w in want if !hex40(w.after ?? "") or w.after_mode != "100644" or [s for s in seen if s.path == w.path and s.after == w.after and s.after_mode == "100644" and (s.before != s.after or s.before_mode != s.after_mode)].len() != 1].is_empty()
}
pure run_ok(pin: Run, actual: ApiRun) -> Bool {
  actual.id == pin.id and actual.run_attempt == pin.attempt and actual.workflow_id == pin.workflow and actual.path == pin.path
  and actual.head_sha == pin.driver and actual.status == "completed" and actual.conclusion == pin.conclusion
  and actual.repository.id == REPO_ID and actual.head_repository.id == REPO_ID
}
pure job_ok(pin: Run, actual: ApiJobs) -> Bool {
  actual.total_count == pin.jobs.len() and actual.jobs.len() == pin.jobs.len()
    and [j for j in pin.jobs if [a for a in actual.jobs if a.id == j.id and a.name == j.name and a.conclusion == j.conclusion
      and a.status == "completed" and a.run_id == pin.id and a.run_attempt == pin.attempt and a.head_sha == pin.driver].len() != 1].is_empty()
    and [j for j in pin.jobs if [other for other in pin.jobs if other.id == j.id or other.name == j.name].len() != 1].is_empty()
}
pure artifact_ok(pin: Run, artifact: Artifact, actual: ApiArtifact) -> Bool {
  actual.id == artifact.id and actual.name == artifact.name and actual.digest == f"sha256:{artifact.sha256}"
    and !actual.expired and actual.size_in_bytes > 0 and actual.workflow_run.id == pin.id
    and actual.workflow_run.repository_id == REPO_ID and actual.workflow_run.head_repository_id == REPO_ID
    and actual.workflow_run.head_sha == pin.driver
}
pure checkout_seen(log: Str, sha: Str) -> Bool {
  let lines = log.split("\n")
  var found = false
  if lines.len() > 1 {
    for i in range(lines.len()-1) {
      let line = lines[i]
      let next = lines[i+1].trim()
      if "[command]" in line and "git log -1 --format=%H" in line and
        (next == sha or next.ends_with(f" {sha}") or next.ends_with(f" '{sha}'")) {
        found = true
      }
    }
  }
  found
}
pure claim_ok(pin: Claim, claim: ClaimBody) -> Bool {
  claim.schema == "stuff.fleet.claim.v2" and claim.claimant == pin.claimant and claim.branch == pin.branch
    and claim.summary == pin.summary and claim.expires_at == pin.expiry and claim.state == "held"
}
pure products_ok(p: Map[Str]) -> Bool {
  p.len() == 3 and [name for name in ["zxsh","zxsht","xsh-test-helper"] if !hex64(p.get(name) ?? "")].is_empty()
}
pure review_ok(p: Policy, pin: ReviewPin, row: Review, extra: Extra) -> Bool {
  row.schema == "bpoz.zxsh-source-evidence-reviewed.v2" and row.disposition == "scoped-source-review-pass"
    and row.raw_disposition == "source-only-hold" and !row.strict_release_qualified and !row.merge_authorized
    and row.base == p.base.sha and row.base_tree == p.base.tree and row.head == p.head.sha and row.head_tree == p.head.tree
    and row.scope_sha256 == pin.scope_sha and row.native_ids == 276 and row.protected == 231 and row.unchanged_legacy == 45
    and row.native_count == {passed: 231, unsupported: 39, differ: 6} and row.raw_failures.len() == 8
    and products_ok(row.products.base) and products_ok(row.products.head)
    and row.negative_controls == 25 and extra.original_negative_controls == 25 and extra.additional_negative_controls == 9
    and extra.total_negative_controls == 34 and !extra.strict_release_qualified and !extra.merge_authorized
    and extra.negative_controls.len() == 9 and [k for k in EXTRA_KEYS if (extra.negative_controls.get(k) ?? "") != "rejected"].is_empty()
}

proc must(ok: Bool, why: Str) -> Result[Unit, Error] { guard ok else { return Err(error.failure(why)) }; Ok(()) }
proc save_cmd(c: Config, exe: Str, argv: List[Str], label: Str, stdin: Path? = null, expected: List[Int] = [0]) -> Result[Path] {
  let out = c.dir / f"{label}.out"
  let err = c.dir / f"{label}.err"
  let command = if let input = stdin { process.command_argv(exe, [exe, @argv], stdin: input, stdout: out, stderr: err, timeout: 90s) } else { process.command_argv(exe, [exe, @argv], stdout: out, stderr: err, timeout: 90s) }
  let status = process.run(command)?
  must(status.exited() and status.exit_code()? in expected, f"command failed: {label}")?
  Ok(out)
}
proc api(c: Config, suffix: Str, label: Str) -> Result[Path] {
  let argv = ["api","--hostname","github.com","--method","GET", if suffix == "" { f"repos/{REPO}" } else { f"repos/{REPO}/{suffix}" }]
  save_cmd(c,c.gh,argv,label)
}
proc commit(c: Config, sha: Str, label: Str) -> Result[ApiCommit] {
  json.decode(api(c,f"git/commits/{sha}",label)?.read_text()?)?.require(ApiCommit)
}
proc pair(c: Config, suffix: Str) -> Result[Pair] {
  let p = json.decode(api(c,"pulls/253",f"pr-{suffix}")?.read_text()?)?.require(ApiPR)?
  let mt = p.merge_commit_sha ?? ""
  must(p.state == "open" and p.number == 253 and p.mergeable == true and p.base.ref == "main"
    and p.base.repo.id == REPO_ID and p.head.repo.id == REPO_ID and hex40(mt),"current PR identity")?
  let main = json.decode(api(c,"git/ref/heads/main",f"main-{suffix}")?.read_text()?)?.require(RefObj)?.object.sha
  must(main == p.base.sha,"base moved")?
  let b = commit(c,p.base.sha,f"base-{suffix}")?
  let h = commit(c,p.head.sha,f"head-{suffix}")?
  let m = commit(c,mt,f"merge-{suffix}")?
  must([i.sha for i in m.parents] == [b.sha,h.sha],"prospective merge parents")?
  Ok({base:{sha:b.sha,tree:b.tree.sha},head:{sha:h.sha,tree:h.tree.sha},merge:{sha:m.sha,tree:m.tree.sha}})
}

proc delta(c: Config) -> Result[List[Leaf]] {
  let a = json.decode(api(c,f"git/trees/{c.policy.base.tree}?recursive=1","base-leaves")?.read_text()?)?.require(ApiTree)?
  let b = json.decode(api(c,f"git/trees/{c.policy.head.tree}?recursive=1","head-leaves")?.read_text()?)?.require(ApiTree)?
  must(!a.truncated and !b.truncated and a.sha == c.policy.base.tree and b.sha == c.policy.head.tree,"tree incomplete")?
  var left: Map[TreeEntry] = {}
  var right: Map[TreeEntry] = {}
  for row in a.tree { if row.type != "tree" { must(row.path not in left,"duplicate left leaf")?; left[row.path] = row } }
  for row in b.tree { if row.type != "tree" { must(row.path not in right,"duplicate right leaf")?; right[row.path] = row } }
  var changes: List[Leaf] = []
  for key in [@left.keys(), @[k for k in right.keys() if k not in left]] {
    let old = if key in left { left[key] } else { null }
    let new = if key in right { right[key] } else { null }
    if old != new {
      changes += [{path:key,before:old?.sha,after:new?.sha,before_mode:old?.mode,after_mode:new?.mode}]
    }
  }
  Ok(changes)
}
proc verify_running(c: Config,pin: Run,label: Str, logs: Bool) -> Result[Unit] {
  let actual = json.decode(api(c,f"actions/runs/{pin.id}",f"{label}-run")?.read_text()?)?.require(ApiRun)?
  must(run_ok(pin,actual),f"{label}: run")?
  if logs {
    must(actual.event == "pull_request" and [p for p in actual.pull_requests if p.number == 253 and p.base.repo.id == REPO_ID and p.head.repo.id == REPO_ID and p.base.sha == c.policy.base.sha and p.head.sha == c.policy.head.sha].len() == 1, f"{label}: PR event pair")?
  }
  let workflow = json.decode(api(c,f"contents/{pin.path}?ref={pin.driver}",f"{label}-workflow")?.read_text()?)?.require(Workflow)?
  must(workflow.sha == pin.blob and workflow.path == pin.path,f"{label}: workflow blob")?
  let jobs = json.decode(api(c,f"actions/runs/{pin.id}/attempts/{pin.attempt}/jobs?per_page=100",f"{label}-jobs")?.read_text()?)?.require(ApiJobs)?
  must(job_ok(pin,jobs),f"{label}: job inventory")?
  if logs {
    for job in pin.jobs {
      # Changes and linux-evidence classify/aggregate; live job success still mandatory.
      continue when job.name in ["changes","linux-evidence"]
      must(job.conclusion == "success",f"{label}: job conclusion")?
      let log = api(c,f"actions/jobs/{job.id}/logs",f"{label}-job-{job.id}")?
      let digest = hash.sha256(log)?.hex()
      let matched = checkout_seen(log.read_text()?, c.policy.merge.sha)
      let receipt = c.dir / f"{label}-job-{job.id}-checkout.json"
      receipt.write(json.encode({job:job.id, sha256:digest, checkout:c.policy.merge.sha, matched:matched})?)?
      # Only keep the hash and checkout witness. Never accumulate bulk logs.
      let _ = save_cmd(c,"rm",["--",log.display()],f"{label}-job-{job.id}-cleanup")?
      must(matched and (job.log_sha == null or job.log_sha == digest),f"{label}: checkout marker")?
    }
  }
  if let artifact = pin.artifact {
    let actual_artifact = json.decode(api(c,f"actions/artifacts/{artifact.id}",f"{label}-artifact")?.read_text()?)?.require(ApiArtifact)?
    must(artifact_ok(pin,artifact,actual_artifact),f"{label}: artifact")?
    must(member(artifact.local_file) and hash.sha256(c.input / artifact.local_file)?.hex() == artifact.sha256,f"{label}: archive bytes")?
  }
  Ok(())
}
proc clock(c: Config,label: Str) -> Result[Str] {
  let now = save_cmd(c,"date",["-u","+%Y-%m-%dT%H:%M:%SZ"],label)?.read_text()?.trim()
  must(utc(now),"UTC clock")?
  Ok(now)
}
proc lease_check(c: Config,label: Str) -> Result[Unit] {
  let lease = c.lease
  must(lease.schema == "bpoz.source-coordinator-lease.v1" and lease.approval == c.policy.approval and lease.base == c.policy.base.sha
    and lease.head == c.policy.head.sha and utc(lease.expires) and clock(c,f"clock-{label}")? < lease.expires,"local coordinator lease")?
  # An already-open read-only fd is probed. Never create or acquire a lease.
  let _ = save_cmd(c,"flock",["-n","-E","73","0"],f"lease-{label}",fp"{lease.lock}",[73])?
  Ok(())
}
pure page_ok(prior: List[ClaimComment], page: List[ClaimComment]) -> Bool {
  page.len() <= 100 and [r for r in page if r.id <= 0 or [q for q in prior if q.id == r.id].len() != 0 or [q for q in page if q.id == r.id].len() != 1].is_empty()
}

proc claim_check(c: Config,label: Str) -> Result[Unit] {
  let pin = c.policy.claim
  let comment = json.decode(api(c,f"issues/comments/{pin.comment}",f"claim-comment-{label}")?.read_text()?)?.require(ClaimComment)?
  must(comment.id == pin.comment and comment.author_association in ["OWNER","MEMBER","COLLABORATOR"] and comment.issue_url == f"https://api.github.com/repos/{REPO}/issues/36" and comment.body.starts_with("<!-- stuff-fleet-claim v2 -->\n"),"untrusted claim comment")?
  # Only the literal v2 JSON fenced block is evaluated, no prose or links.
  let fields = comment.body.split("```json\n")
  must(fields.len() == 2,"claim fence")?
  let claim = json.decode(fields[1].split("\n```")[0])?.require(ClaimBody)?
  must(claim_ok(pin,claim),"claim body")?
  let show = json.decode(save_cmd(c,c.fleet.display(),["claim","show",f"{REPO}#36","--as",pin.claimant,"--json"],f"fleet-show-{label}")?.read_text()?)?.require(FleetShow)?
  let live = show.claim
  must(show.live and show.schema == "stuff.fleet.claim-result.v1" and show.target.repository == REPO and show.target.number == 36 and show.result == "yours" and show.mirror_error == null and live != null and live?.state == "held" and live?.claimant == pin.claimant
    and live?.branch == pin.branch and live?.summary == pin.summary and live?.expires_at == pin.expiry and utc(pin.expiry)
    and clock(c,f"claim-now-{label}")? < pin.expiry,"not working live winner")?
  var all: List[ClaimComment] = []
  var complete = false
  for page in range(1,101) {
    let rows = json.decode(api(c,f"issues/36/comments?per_page=100&page={page}",f"claim-pages-{label}-{page}")?.read_text()?)?.require(List[ClaimComment])?
    must(page_ok(all,rows),"duplicate, invalid, or oversized claim page")?
    all = [@all,@rows]
    if rows.len() < 100 { complete = true; break }
  }
  must(complete,"claim pagination incomplete")?
  # The Fleet command determines liveness and ordering. Require exactly one copy of its returned winner, and its exact numeric identity.
  must([r for r in all if r.id == pin.comment and r.body == comment.body].len() == 1 and [r for r in all if r.id != pin.comment and pin.claimant in r.body].is_empty(), "claim identity ambiguous")?
  let labels = json.decode(api(c,"issues/36/labels?per_page=100",f"labels-{label}")?.read_text()?)?.require(List[Label])?
  must(labels.len() < 100 and [x for x in labels if x.name == "claimed"].len() == 1,"claim mirror")?
  Ok(())
}
proc rules(c: Config,label: Str) -> Result[Unit] {
  let rule = json.decode(api(c,"rulesets/30743002",f"rules-{label}")?.read_text()?)?.require(RuleSet)?
  must(rule.id == 30743002 and rule.enforcement == "active" and rule.bypass_actors.is_empty(),"changed ruleset")?
  let checks = [r for r in rule.rules if r.type == "required_status_checks"]
  must(checks.len() == 1,"required check changed")?
  guard let raw = checks[0].parameters else { return Err(error.failure("missing rule parameters")) }
  let p = raw.require(Required)?
  must(p.strict_required_status_checks_policy and p.required_status_checks.len() == 1 and p.required_status_checks[0].context == "fleet-policy" and p.required_status_checks[0].integration_id == 15368,"Fleet rules weakened")?
  Ok(())
}
proc marker(c: Config,archive: Artifact,name: Str,sha: Str,label: Str) -> Result[Path] {
  must(member(name),"archive member")?
  let zip = c.input / archive.local_file
  let names = save_cmd(c,"unzip",["-Z1",zip.display()],f"{label}-members")?.read_text()?.split("\n")
  must([n for n in names if n == name].len() == 1,"missing/duplicate marker")?
  let result = save_cmd(c,"unzip",["-p",zip.display(),name],f"{label}-marker")?
  must(hash.sha256(result)?.hex() == sha,"changed hosted marker")?
  Ok(result)
}
proc review(c: Config,pin: ReviewPin,replay: Run) -> Result[Unit] {
  let scope_path = c.input / "scope.json"
  must(hash.sha256(scope_path)?.hex() == pin.scope_sha and hash.sha256(c.input / "frozen-tests.tsv")?.hex() == INVENTORY
    and hash.sha256(c.input / "frozen-passing.txt")?.hex() == PASSING and hash.sha256(c.input / "focused.json")?.hex() == pin.focused_sha
    and hash.sha256(c.input / "reviewer.py")?.hex() == pin.verifier_sha,"trusted replay input drift")?
  let blob = save_cmd(c,"git",["hash-object",(c.input / "reviewer.py").display()],"reviewer-blob")?.read_text()?.trim()
  must(blob == pin.verifier_blob,"reviewer git blob")?
  let scope = json.decode(scope_path.read_text()?)?.require(Scope)?
  must(scope.reference.source == REF and scope.inventory_sha256 == INVENTORY and scope.passing_sha256 == PASSING
    and scope.total == 276 and scope.protected == 231 and scope.changed.len() == 5
    and [l for l in c.policy.leaves if (scope.changed.get(l.path) ?? "") != (l.after ?? "")].is_empty(),"scope/reference")?
  let local = c.input / "review.json"
  let extras = c.input / "extra.json"
  must(hash.sha256(local)?.hex() == pin.result_sha and hash.sha256(extras)?.hex() == pin.extra_sha,"local replay result")?
  let row = json.decode(local.read_text()?)?.require(Review)?
  let extra = json.decode(extras.read_text()?)?.require(Extra)?
  must(review_ok(c.policy,pin,row,extra),"offline review or controls")?
  guard let art = replay.artifact else { return Err(error.failure("missing replay artifact")) }
  let identity = json.decode(marker(c,art,"identity.json",pin.identity_sha,"hosted-identity")?.read_text()?)?.require(HostedIdentity)?
  must(identity.schema == "bpoz.authenticated-current-source-review.v1" and identity.base == c.policy.base.sha and identity.base_tree == c.policy.base.tree and identity.head == c.policy.head.sha and identity.head_tree == c.policy.head.tree and identity.driver == replay.driver and identity.original_run == c.policy.source.id and c.policy.source.jobs.len() == 1 and identity.original_job == c.policy.source.jobs[0].id and identity.original_artifact == c.policy.source.artifact?.id and identity.original_zip_sha256 == c.policy.source.artifact?.sha256 and identity.current_pair_at_observation and !identity.merge_authorized and !identity.strict_release_qualified,"replay lineage")?
  let hosted = json.decode(marker(c,art,pin.hosted_result_member,pin.hosted_result_sha,"hosted-review")?.read_text()?)?.require(Review)?
  let hosted_extra = json.decode(marker(c,art,pin.hosted_extra_member,pin.hosted_extra_sha,"hosted-extra")?.read_text()?)?.require(Extra)?
  must(hosted == row and hosted_extra == extra and review_ok(c.policy,pin,hosted,hosted_extra),"hosted review does not match independent replay")?
  Ok(())
}

proc admission() -> Result[Int] {
  must(args.len() == 6,"expected CONTRACT INPUT_DIR FRESH_RECEIPT_DIR GH FLEET LEASE")?
  let policy = json.decode(fp"{args[0]}".read_text()?)?.require_exact(Policy)?
  must(policy.schema == "bpoz.source-admission-policy.v1" and policy.approval != "" and
    [r for r in [policy.base,policy.head,policy.merge] if !hex40(r.sha) or !hex40(r.tree)].is_empty()
    and leaf_ok(policy.leaves,policy.leaves),"invalid/coordinator scope")?
  # No network reads until an actually reviewed, authenticated corrected
  # evidence contract has been made complete by the coordinator.
  guard let replay = policy.replay else { return Err(error.failure("HOLD: authenticated corrected replay absent")) }
  guard let ci = policy.ci else { return Err(error.failure("HOLD: exact ordinary CI absent")) }
  guard let fleet = policy.fleet else { return Err(error.failure("HOLD: exact Fleet CI absent")) }
  guard let pin = policy.review else { return Err(error.failure("HOLD: independently reviewed receipt absent")) }
  must(policy.source.conclusion == "failure" and replay.conclusion == "success" and ci.conclusion == "success" and fleet.conclusion == "success"
    and policy.source.artifact != null and replay.artifact != null and ci.jobs.len() == 22 and fleet.jobs.len() == 1
    and fleet.jobs[0].name == "fleet-policy","original red or expected checks changed")?
  let c = Config(policy:,input:fp"{args[1]}",dir:fp"{args[2]}",gh:args[3],fleet:fp"{args[4]}",
    lease:json.decode(fp"{args[5]}".read_text()?)?.require_exact(LocalLease)?)
  lease_check(c,"before")
  claim_check(c,"before")
  rules(c,"before")
  let repo = json.decode(api(c,"","repo")?.read_text()?)?.require(Repo)?
  must(repo.id == REPO_ID and repo.full_name == REPO,"repository identity")?
  must(pair_ok(policy,pair(c,"before")?),"stale pair")?
  must(leaf_ok(policy.leaves,delta(c)?),"scope path/blob changed")?
  verify_running(c,policy.source,"original",false)
  verify_running(c,replay,"replay",false)
  review(c,pin,replay)
  verify_running(c,ci,"ci",true)
  verify_running(c,fleet,"fleet",true)
  let check = json.decode(api(c,f"check-runs/{fleet.jobs[0].id}","fleet-app")?.read_text()?)?.require(Check)?
  must(check.name == "fleet-policy" and check.head_sha == policy.head.sha and check.app.id == 15368 and check.status == "completed" and check.conclusion == "success","Fleet check App")?
  must(pair_ok(policy,pair(c,"after")?),"stale final pair")?
  rules(c,"after")
  claim_check(c,"after")
  lease_check(c,"after")
  print (json.encode({schema:"bpoz.zxsh-source-integration.v1",disposition:"source-only-pass",
    base:policy.base,head:policy.head,integration_tree:policy.merge.tree,
    source_run:policy.source.id,replay_run:replay.id,ci_run:ci.id,fleet_run:fleet.id,
    scope_sha256:pin.scope_sha,native_ids:276,protected:231,
    strict_release_qualified:false,merge_authorized:false})?)
  Ok(0)
}
proc self_test() -> Result[Int, Error] {
  guard args.len() == 4 else { return Err(error.failure("self-test CONTRACT INPUT_DIR LIVE_DIR")) }
  let p = json.decode(fp"{args[1]}".read_text()?)?.require_exact(Policy)?
  let input = fp"{args[2]}"
  let live = fp"{args[3]}"
  guard let pin = p.review else { return Err(error.failure("fixture review absent")) }
  guard let replay = p.replay else { return Err(error.failure("fixture replay absent")) }
  let row = json.decode((input / "review.json").read_text()?)?.require(Review)?
  let extra = json.decode((input / "extra.json").read_text()?)?.require(Extra)?
  let run_row = json.decode((live / f"{replay.id}-run.json").read_text()?)?.require(ApiRun)?
  let jobs = json.decode((live / f"{replay.id}-jobs.json").read_text()?)?.require(ApiJobs)?
  let pair = Pair(base:p.base,head:p.head,merge:p.merge)
  let artifact = json.decode((input / "original-artifact.json").read_text()?)?.require(ApiArtifact)?
  guard let source_art = p.source.artifact else { return Err(error.failure("fixture original absent")) }
  let claim_comment = json.decode((input / "claim-comment.json").read_text()?)?.require(ClaimComment)?
  let claim_row = json.decode(claim_comment.body.split("```json\n")[1].split("\n```")[0])?.require(ClaimBody)?
  let marker_text = f"2027-01-02T09:20:00.000Z [command]/usr/bin/git log -1 --format=%H\n2027-01-02T09:20:00.001Z '{p.merge.sha}'\n"
  let checks = [
    {name:"valid first claim page",ok:page_ok([], [claim_comment])},
    {name:"valid empty end page",ok:page_ok([claim_comment],[])},
    {name:"reject duplicate page ID",ok:!page_ok([], [claim_comment,claim_comment])},
    {name:"reject duplicate across pages",ok:!page_ok([claim_comment],[claim_comment])},
    {name:"reject invalid comment ID",ok:!page_ok([], [{...claim_comment,id:0}])},
    {name:"actual nullable claim",ok:claim_ok(p.claim,claim_row) and claim_comment.id == p.claim.comment},
    {name:"reject mismatched claim branch",ok:!claim_ok(p.claim,{...claim_row,branch:"wrong"})},
    {name:"reject mismatched claim summary",ok:!claim_ok(p.claim,{...claim_row,summary:"wrong"})},
    {name:"actual reviewed pair", ok:pair_ok(p,pair)},
    {name:"reject stale head",ok:!pair_ok(p,{...pair,head:{...p.head,sha:p.base.sha}})},
    {name:"reject stale tree",ok:!pair_ok(p,{...pair,merge:{...p.merge,tree:p.base.tree}})},
    {name:"exact scoped leaves",ok:leaf_ok(p.leaves,p.leaves)},
    {name:"reject missing leaf",ok:!leaf_ok(p.leaves,p.leaves[1..])},
    {name:"reject foreign leaf",ok:!leaf_ok(p.leaves,[{...p.leaves[0],path:"README.md"},@p.leaves[1..]])},
    {name:"reject changed leaf blob",ok:!leaf_ok(p.leaves,[{...p.leaves[0],after:p.base.sha},@p.leaves[1..]])},
    {name:"actual run",ok:run_ok(replay,run_row)},
    {name:"reject wrong run",ok:!run_ok(replay,{...run_row,id:run_row.id+1})},
    {name:"reject wrong attempt",ok:!run_ok(replay,{...run_row,run_attempt:2})},
    {name:"reject wrong driver",ok:!run_ok(replay,{...run_row,head_sha:p.head.sha})},
    {name:"reject failed replay",ok:!run_ok(replay,{...run_row,conclusion:"failure"})},
    {name:"actual jobs",ok:job_ok(replay,jobs)},
    {name:"reject missing job",ok:!job_ok(replay,ApiJobs(total_count:0,jobs:[]))},
    {name:"actual source artifact",ok:artifact_ok(p.source,source_art,artifact)},
    {name:"reject wrong artifact digest",ok:!artifact_ok(p.source,source_art,{...artifact,digest:"sha256:bad"})},
    {name:"reject expired artifact",ok:!artifact_ok(p.source,source_art,{...artifact,expired:true})},
    {name:"exact checkout marker",ok:checkout_seen(marker_text,p.merge.sha)},
    {name:"reject wrong checkout hash",ok:!checkout_seen(marker_text,p.head.sha)},
    {name:"reject unbound hash",ok:!checkout_seen(f"arbitrary text {p.merge.sha}",p.merge.sha)},
    {name:"actual independent review",ok:review_ok(p,pin,row,extra)},
    {name:"reject wrong review scope",ok:!review_ok(p,pin,{...row,scope_sha256:"bad"},extra)},
    {name:"reject lost protected test",ok:!review_ok(p,pin,{...row,protected:230},extra)},
    {name:"reject missing control",ok:!review_ok(p,pin,row,{...extra,total_negative_controls:33})},
    {name:"reject escaped strict release",ok:!review_ok(p,pin,{...row,strict_release_qualified:true},extra)},
    {name:"reject escaped merge",ok:!review_ok(p,pin,row,{...extra,merge_authorized:true})},
  ]
  for check in checks { print (json.encode(check)?) }
  Ok(if [c for c in checks if !c.ok].is_empty() { 0 } else { 2 })
}
if args.len() > 0 and args[0] == "--self-test" { exit self_test()? }
let result = admission()
if let Ok(code) = result { exit code }
print (json.encode({schema:"bpoz.zxsh-source-integration.v1",disposition:"source-only-hold",
  strict_release_qualified:false,merge_authorized:false,reason: match result { Err(e) => e.message, Ok(_) => "internal unexpected" }})?)
exit 2

