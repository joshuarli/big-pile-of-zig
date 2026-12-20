##! Validate qualification milestones and schedule the remaining actions.

use values

const sha256 = rx"^[0-9a-f]{64}$"

type State = {id: Str, reached: List[Str], next: Str?, problems: List[Str], published: Bool}

pure repr(value: Any) -> Str {
  if value is null {
    "None"
  } else if let Ok(text) = value.require(Str) {
    f"'{text}'"
  } else {
    codec.encode("json", value) ?? ""
  }
}

pure strings(row: values.Object, key: Str) -> List[Str] {
  let empty: List[Any] = []
  let items = values.field(row, key).require(List[Any]) ?? empty
  [item.require(Str) ?? "" for item in items if item is Str]
}

pure object(row: values.Object, key: Str) -> values.Object {
  let empty: values.Object = {}
  values.field(row, key).require(values.Object) ?? empty
}

pure head(consumer: values.Object, repositories: values.Object) -> List[Str] {
  let repo = values.text(consumer, "repository")
  let revision = values.text(consumer, "revision")
  if repo == null or revision == null {
    return ["consumer record needs repository and revision"]
  }

  let current = values.text(object(repositories, repo.split("#")[0]), "default_sha")
  if current != null and revision != current {
    return [f"{repo} moved from {revision[..12]} to {current[..12]}; requalify on the current head"]
  }

  []
}

pure selection(record: values.Object, accepted: Set[Str], old: Set[Str], require_new: Bool) -> List[Str] {
  let data = object(record, "selection")
  let method = values.text(data, "method") ?? ""
  if ! (method in ["install-receipt", "provenance", "resolved-path"]) {
    return [
      f"selection method {repr(values.field(data, "method"))} does not prove which bytes ran; use one of install-receipt, provenance, resolved-path",
    ]
  }

  var problems = []
  let executable = values.text(data, "path")
  if executable != null and ! [prefix for prefix in [
    "/usr/bin/",
    "/usr/local/bin/",
    "/bin/",
    "/opt/homebrew/",
    "/usr/lib/",
  ] if executable.starts_with(prefix)].is_empty() {
    problems = [f"the consumer resolved the system tool {executable}"]
  }

  let digest = values.text(data, "artifact_sha256")
  if digest == null or ! sha256.matches(digest) {
    problems = [@problems, "selection needs artifact_sha256 of the installed archive"]
  } else if digest in old and ! (digest in accepted) {
    problems = [@problems, f"the consumer used the previous artifact {digest[..12]}"]
  } else if require_new and ! accepted.is_empty() and ! (digest in accepted) {
    problems = [@problems, f"the consumer used artifact {digest[..12]}, which is not the qualified candidate"]
  }

  if method == "resolved-path" and values.text(data, "executable_sha256") == null {
    problems = [@problems, "resolved-path selection needs executable_sha256"]
  }

  problems
}

pure assessment(records: List[values.Object], revision: Str?) -> Result[List[Str]] {
  let entries = [object(record, "assessment") for record in records if ! (values.field(record, "assessment") is null)]
  if entries.is_empty() {
    return Ok(["an upgrade assessment is required before propagation"])
  }

  var problems = []
  for entry in entries {
    for key in ["current", "proposed"] {
      if values.text(entry, key) == null {
        problems = [@problems, f"assessment needs {key}"]
      }
    }

    let proposed = values.text(entry, "proposed")
    if revision != null and proposed != null and ! (revision in proposed) {
      problems = [@problems, f"assessment proposes '{proposed}'; the plan targets '{revision}'"]
    }

    if [source for source in strings(entry, "sources") if source != ""].is_empty() {
      problems = [
        @problems,
        "assessment needs its sources: release notes, migration guides, advisories, upstream changes",
      ]
    }

    let changes = values.rows(entry, "changes")?
    if changes.is_empty() {
      problems = [@problems, "assessment needs at least one change with a disposition"]
    }

    for index, change in changes {
      let disposition = values.text(change, "disposition") ?? ""
      if values.text(change, "summary") == null {
        problems = [@problems, f"changes[{index}] needs a summary"]
      }

      if ! (disposition in ["adopted", "already-covered", "deferred", "migrated", "not-applicable"]) {
        problems = [
          @problems,
          f"changes[{index}] disposition must be one of adopted, already-covered, deferred, migrated, not-applicable",
        ]
      }

      if disposition == "not-applicable" and values.text(change, "reason") == null {
        problems = [@problems, f"changes[{index}] not-applicable needs a reason"]
      }

      if disposition == "deferred" and values.text(change, "blocker") == null {
        problems = [@problems, f"changes[{index}] deferred needs a blocker or reassessment condition"]
      }
    }
  }

  Ok(problems)
}

type Qualification = {candidates: Map[Str, Str], qualified: Set[Str], problems: List[Str]}

pure qualify(
  milestone: Str,
  records: List[values.Object],
  action: values.Object,
  prior: Qualification,
  old: Set[Str],
  repositories: values.Object,
) -> Result[Qualification] {
  let revision = values.text(action, "revision")
  var candidates = prior.candidates
  var qualified = prior.qualified
  var problems = []
  for record in records {
    if values.text(record, "command") == null and milestone != "researched" {
      problems = [@problems, "record has no verification command"]
    }

    if values.text(record, "url") == null and milestone in ["landed", "published-verified"] {
      problems = [@problems, "record needs the run, commit or release URL"]
    }
  }

  let required = strings(action, "canaries")
  if milestone == "researched" {
    problems = [@problems, @assessment(records, revision)?]
  } else if milestone == "candidate-built" or milestone == "producer-validated" {
    for record in records {
      let producer = object(record, "producer")
      let ran = values.text(producer, "revision")
      if revision != null and ran != revision and values.text(producer, "upstream") != revision {
        if milestone == "candidate-built" {
          problems = [
            @problems,
            f"candidate built from {repr(values.field(producer, "revision"))}; the plan targets '{revision}'",
          ]
        } else if ran != null {
          problems = [@problems, "producer validation ran on a different revision than the candidate"]
        }
      }

      if milestone == "candidate-built" {
        for artifact in values.rows(record, "artifacts")? {
          let digest = values.text(artifact, "sha256")
          let target = values.text(artifact, "target")
          if digest == null or target == null or ! sha256.matches(digest) {
            problems = [@problems, "candidate artifact needs target and sha256"]
          } else {
            candidates = candidates.set(target, digest)
          }
        }
      }
    }

    if milestone == "candidate-built" and candidates.is_empty() {
      problems = [@problems, "no candidate artifacts recorded"]
    }
  } else if milestone == "canaries-passed" {
    var covered: Set[Str] = set.empty()
    for record in records {
      let consumer = object(record, "consumer")
      let accepted = qualified | set.from([entry.value for entry in candidates])
      problems = [@problems, @selection(record, accepted, old, true), @head(consumer, repositories)]
      let repo = values.text(consumer, "repository")
      if repo != null {
        covered = covered.add(repo)
      }

      let digest = values.text(object(record, "selection"), "artifact_sha256")
      if digest != null {
        qualified = qualified.add(digest)
      }
    }

    let missing = [canary for canary in required if ! (canary in covered or canary.split("#")[0] in covered)]
    if ! missing.is_empty() {
      problems = [@problems, "no passing canary record for " + missing.join(", ")]
    }
  } else if milestone == "published-verified" {
    let publications = [record for record in records if values.field(record, "selection") is null]
    let published = set.from(
      [
        values.text(item, "sha256") ?? "None"
        for record in publications
        for item in values.rows(record, "artifacts")?
      ],
    )
    let empty: Set[Str] = set.empty()
    var requalified: Map[Str, Set[Str]] = {}
    for record in records {
      continue when values.field(record, "selection") is null
      let consumer = object(record, "consumer")
      let digest = values.text(object(record, "selection"), "artifact_sha256") ?? "None"
      problems = [@problems, @selection(record, published, old, true), @head(consumer, repositories)]
      requalified = requalified.set(
        digest,
        (requalified.get(digest) ?? empty).add(values.text(consumer, "repository") ?? "None"),
      )
    }

    for entry in requalified {
      if [canary for canary in required if ! (canary.split("#")[0] in entry.value)].is_empty() {
        qualified = qualified.add(entry.key)
      }
    }

    if publications.is_empty() {
      problems = [@problems, "no publication record with artifacts"]
    }

    for record in publications {
      let artifacts = values.rows(record, "artifacts")?
      for artifact in artifacts {
        let digest = values.text(artifact, "sha256")
        let target = values.text(artifact, "target")
        if digest == null or target == null {
          problems = [@problems, "published artifact needs target and sha256"]
        } else if ! candidates.is_empty() and digest != (candidates.get(target) ?? "") and ! (digest in qualified) {
          let candidate = candidates.get(target) ?? "None"
          problems = [
            @problems,
            f"published {target} bytes {digest[..12]} differ from the qualified candidate {candidate[..12]}; rerun every required canary against the published digest and record it under published-verified",
          ]
        }
      }

      let targets = [values.text(artifact, "target") ?? "" for artifact in artifacts]
      if ! [target for target in candidates.keys() if ! (target in targets)].is_empty() {
        problems = [@problems, "publication does not cover every qualified target"]
      }
    }
  } else if milestone in ["validated", "consumers-verified"] {
    for record in records {
      let consumer = object(record, "consumer")
      if milestone == "validated" and ! consumer.is_empty() {
        problems = [@problems, @head(consumer, repositories)]
      }

      if ! (values.field(record, "selection") is null) {
        problems = [@problems, @selection(record, set.empty(), old, false)]
      }
    }
  }

  Ok({candidates, qualified, problems})
}

pure evaluate(
  id: Str,
  action: values.Object,
  records: List[values.Object],
  actions: List[values.Object],
  repositories: values.Object,
) -> Result[State] {
  let milestones = strings(action, "milestones")
  let node = id.split(":")[1..].join(":")
  let old = set.from(
    [
      digest
      for row in actions
      for edge in values.rows(row, "because")?
      if values.text(row, "id") == id or values.text(edge, "provider") == node
      for digest in strings(edge, "digests")
    ],
  )
  var reached = []
  var problems = []
  var pending = []
  let empty: List[values.Object] = []
  var grouped: Map[Str, List[values.Object]] = {}
  for record in records {
    let milestone = values.text(record, "milestone")
    if milestone == null or ! (milestone in milestones) {
      problems = [@problems, f"milestone {repr(milestone)} does not belong to {id}"]
    } else if ! (values.field(record, "result") is "passed") {
      problems = [
        @problems,
        f"{milestone}: recorded result {repr(values.field(record, "result"))}; repair before continuing",
      ]
    } else {
      if ! (milestone in grouped) {
        pending = [@pending, milestone]
      }

      grouped = grouped.set(milestone, [@grouped.get(milestone) ?? empty, record])
    }
  }

  let no_candidates: Map[Str, Str] = {}
  let no_digests: Set[Str] = set.empty()
  var qualification: Qualification = Qualification(no_candidates, no_digests, [])
  for milestone in milestones {
    let items = grouped.get(milestone) ?? empty
    break when items.is_empty()
    let outcome: Qualification = qualify(milestone, items, action, qualification, old, repositories)?
    if ! outcome.problems.is_empty() {
      problems = [@problems, @[f"{milestone}: {reason}" for reason in outcome.problems]]
      break
    }

    qualification = outcome
    reached = [@reached, milestone]
  }

  let next: Str? = if reached.len() < milestones.len() { milestones[reached.len()] } else { null }
  let unreachable = [milestone for milestone in pending if ! (milestone in reached)]
  if ! unreachable.is_empty() and problems.is_empty() and next != null {
    problems = [f"records for {unreachable.join(", ")} skip the earlier milestone {next}"]
  }

  let published = problems.is_empty() and (if "published-verified" in milestones { "published-verified" in reached } else { next == null })
  Ok({id, reached, next, problems, published})
}

## Check frozen evidence against the current graph and optional baseline.
export pure check(
  plan_doc: values.Object,
  evidence_doc: values.Object,
  current: Map[Str, Str],
  captured: values.Object?,
) -> Result[values.Object, Error] {
  let expected = object(plan_doc, "fingerprints")
  let stale = [
    f"{name} inputs changed since the plan; replan and requalify the affected actions"
    for name in ["inventory", "policy"]
    if values.text(expected, name) != (if let Ok(value) = current.get(name) { value } else { null })
  ]
  var record_problems = []
  if ! (values.field(evidence_doc, "schema") is 1) {
    record_problems = ["evidence schema must be 1"]
  }

  if values.field(evidence_doc, "plan") != values.field(plan_doc, "id") {
    record_problems = [
      @record_problems,
      f"evidence belongs to plan {repr(values.field(evidence_doc, "plan"))}, not {repr(values.field(plan_doc, "id"))}",
    ]
  }

  let actions = [row for row in values.rows(plan_doc, "actions")? if values.text(row, "id") != null]
  let ids = [values.field(action, "id").require(Str)? for action in actions]
  let empty: List[values.Object] = []
  var records: Map[Str, List[values.Object]] = {}
  for index, record in values.rows(evidence_doc, "records")? {
    let id = values.text(record, "action")
    if id == null {
      record_problems = [@record_problems, f"records[{index}]: needs an action id"]
    } else if ! (id in ids) {
      record_problems = [@record_problems, f"records[{index}]: unknown action {id}"]
    } else {
      records = records.set(id, [@records.get(id) ?? empty, record])
    }
  }

  let no_repositories: values.Object = {}
  let repositories = if captured == null { no_repositories } else { object(captured, "repositories") }
  var states: Map[Str, State] = {}
  for index, id in ids {
    states = states.set(id, evaluate(id, actions[index], records.get(id) ?? empty, actions, repositories)?)
  }

  var eligible = []
  var blocked = []
  if stale.is_empty() and record_problems.is_empty() {
    for index, id in ids {
      let state = states.get(id)?
      continue when state.next == null
      let row = actions[index]
      var waiting: List[Str] = []
      var failure = false
      for item in strings(row, "prerequisites") {
        if let Ok(prerequisite) = states.get(item) {
          if ! prerequisite.published {
            waiting = [@waiting, item]
            failure = failure or ! prerequisite.problems.is_empty()
          }
        } else {
          waiting = [@waiting, item]
        }
      }

      let own = ! [reason for reason in strings(row, "blockers") if ! reason.starts_with("blocked by ")].is_empty()
      if own or failure or ! state.problems.is_empty() or values.field(row, "status") is "held" {
        blocked = [@blocked, id]
      } else if waiting.is_empty() {
        eligible = [@eligible, id]
      }
    }
  }

  var output: List[values.Object] = []
  var ok = stale.is_empty() and record_problems.is_empty()
  for id in ids {
    let state: State = states.get(id)?
    let row: values.Object = {id, reached: state.reached, next: state.next, problems: state.problems}
    output = [@output, row]
    ok = ok and state.problems.is_empty()
  }

  Ok({ok, stale_inputs: stale, record_problems, eligible, blocked, actions: output})
}
