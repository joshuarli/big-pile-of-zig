##! Plan dependency-ordered upgrades from captured fleet inputs.

use baseline
use evidence
use graph
use inventory
use manifest
use plan
use repomod.reference
use values

proc catalog_file() -> Path {
  let name = e"REPOMOD_CATALOG" ?? "fleet/catalog.toml"
  fp"{name}"
}

proc print_diagnostics(items: List[graph.Diagnostic]) {
  for item in items {
    io.write_stderr(graph.diagnostic(item) + "\n")
  }
}

proc read_manifest(file: Path) [fs, error, io] -> Result[manifest.Manifest] {
  guard file.exists() else {
    io.write_stderr(f"error: {file}: manifest not found\n")
    exit 1
  }

  let result = manifest.load(file)
  if let Err(problem) = result {
    io.write_stderr(f"error: {file.name()}: {problem.message}\n")
    exit 1
  }

  result
}

proc render(document: values.Object) {
  let id = values.field(document, "id").require(Str)?
  let targets = values.rows(document, "targets")?
  let actions = values.rows(document, "actions")?
  let concurrency = values.field(document, "concurrency").require(Int)?
  print f"plan {id}: {targets.len()} targets, {actions.len()} actions, concurrency {concurrency}"
  for action in actions {
    let status = values.field(action, "status").require(Str)?
    let action_id = values.field(action, "id").require(Str)?
    let wave = values.field(action, "wave").require(Int)?
    let revision = values.text(action, "revision")
    let suffix = if revision == null { "" } else { " @ " + revision[..12] }
    let padding = "        "[..8 - status.count_chars()]
    print f"  wave {wave} {status}{padding} {action_id}{suffix}"
    for blocker in values.field(action, "blockers").require(List[Str])? {
      print f"      blocker: {blocker}"
    }
  }

  for cycle in values.rows(document, "cycles")? {
    let name = values.text(cycle, "explained_by")
    let explanation = if name == null { "UNEXPLAINED" } else { "bootstrap " + name }
    let nodes = values.field(cycle, "nodes").require(List[Str])?
    print f"cycle ({explanation}): {nodes.join(", ")}"
  }

  let unaffected = values.field(document, "unaffected_failures").require(List[Str])?
  if ! unaffected.is_empty() {
    print f"unrelated baseline failures: {unaffected.len()}"
    for item in unaffected {
      print f"  {item}"
    }
  }

  let gaps = values.field(document, "coverage_gaps").require(List[Str])?
  print f"coverage gaps: {gaps.len()}"
  Ok()
}

cli main(...unknown: List[Str]) [error, io] with {
  name: "upgrades",
  help: reference.upgrades_page + "\n\nFull reference: repomod -h",
} {
  if ! unknown.is_empty() {
    io.write_stderr(f"upgrades: unsupported command {unknown[0]}\n")
  }

  exit 2
}

cli main baseline(status: Path) [fs, error, io] with {
  name: "upgrades baseline",
  help: reference.upgrades_baseline_page + "\n\nFull reference: repomod -h",
  parameters: {status: {form: "--status PATH"}},
} {
  print (codec.encode("json", baseline.from_status(codec.read("json", status)?)?)?)
  Ok()
}

cli main validate(
  manifest_file = p"fleet/upgrades.toml",
  catalog = catalog_file(),
  inventory_root = p"fleet/dependencies/v1",
  machine = false,
) [fs, process, env, time, error, io] with {
  name: "upgrades validate",
  help: reference.upgrades_validate_page + "\n\nFull reference: repomod -h",
  parameters: {
    manifest_file: {
      form: "--manifest PATH",
    },
    inventory_root: {
      form: "--inventory PATH",
    },
    machine: {
      form: "--json",
    },
  },
} {
  let policy = read_manifest(manifest_file)?
  let captured = inventory.load(catalog, inventory_root, manifest_file, policy)?
  let errors = [item for item in captured.diagnostics if item.level == "error"].len()
  if machine {
    let result: values.Object = {
      ok: errors == 0,
      diagnostics: captured.diagnostics,
      fingerprints: captured.fingerprints,
    }
    print (codec.encode("json", result)?)
  } else {
    print_diagnostics(captured.diagnostics)
    print f"{captured.repositories.len()} nodes, {captured.edges.len()} edges; {errors} errors, {captured.diagnostics.len() - errors} warnings"
  }

  exit 1 when errors > 0
  Ok()
}

cli main graph(
  manifest_file = p"fleet/upgrades.toml",
  catalog = catalog_file(),
  inventory_root = p"fleet/dependencies/v1",
  platform = "",
  machine = false,
) [fs, process, env, time, error, io] with {
  name: "upgrades graph",
  help: reference.upgrades_graph_page + "\n\nFull reference: repomod -h",
  parameters: {
    manifest_file: {
      form: "--manifest PATH",
    },
    inventory_root: {
      form: "--inventory PATH",
    },
    machine: {
      form: "--json",
    },
  },
} {
  let policy = read_manifest(manifest_file)?
  let captured = inventory.load(catalog, inventory_root, manifest_file, policy)?
  let target_platform = if platform == "" { null } else { platform }
  let result = plan.describe(captured, policy, target_platform)?
  if machine {
    print (codec.encode("json", result)?)
  } else {
    print_diagnostics(captured.diagnostics)
    let consumers = set.from([edge.consumer for edge in graph.ordering(captured.edges, target_platform)])
    var waves: Map[Str, List[Str]] = {}
    let empty: List[Str] = []
    for row in values.rows(result, "nodes")? {
      let node = values.field(row, "node").require(Str)?
      let count = values.field(row, "transitive_consumers").require(Int)?
      if count > 0 or node in consumers {
        let wave = values.field(row, "wave").require(Int)?
        let key = f"{wave}"
        waves = waves.set(key, [@waves.get(key) ?? empty, f"  {node} ({count} transitive consumers)"])
      }
    }

    for wave in set.from([key as Int for key in waves.keys()]).to_list() {
      print f"wave {wave}:"
      for item in waves.get(f"{wave}")? {
        print $item
      }
    }

    for cycle in values.rows(result, "cycles")? {
      let name = values.text(cycle, "explained_by")
      let explanation = if name == null { "UNEXPLAINED" } else { "bootstrap " + name }
      let nodes = values.field(cycle, "nodes").require(List[Str])?
      print f"cycle ({explanation}): {nodes.join(", ")}"
      for edge in values.rows(cycle, "edges")? {
        let provider = values.text(edge, "provider") ?? ""
        let consumer = values.text(edge, "consumer") ?? ""
        let kind = values.text(edge, "kind") ?? ""
        let input = values.table(edge, "evidence")?
        print f"  {provider} -> {consumer} [{kind}] {values.text(input, "path") ?? ""} {values.text(input, "locator") ?? ""}"
      }
    }

    let gaps = [entry.value for entry in captured.coverage if ! (entry.value.state in ["covered", "partial"])]
    print f"coverage: {captured.coverage.len() - gaps.len()} covered or partial, {gaps.len()} other"
    for item in gaps {
      print f"  {item.repository}: {item.state}: {item.detail}"
    }
  }

  exit 1 unless [item for item in captured.diagnostics if item.level == "error"].is_empty()
  Ok()
}

cli main explain(
  producer: Str,
  consumer: Str,
  manifest_file = p"fleet/upgrades.toml",
  catalog = catalog_file(),
  inventory_root = p"fleet/dependencies/v1",
  machine = false,
) [fs, process, env, time, error, io] with {
  name: "upgrades explain",
  help: reference.upgrades_explain_page + "\n\nFull reference: repomod -h",
  parameters: {
    producer: {
      form: "--producer REPO",
    },
    consumer: {
      form: "--consumer REPO",
    },
    manifest_file: {
      form: "--manifest PATH",
    },
    inventory_root: {
      form: "--inventory PATH",
    },
    machine: {
      form: "--json",
    },
  },
} {
  let policy = read_manifest(manifest_file)?
  let captured = inventory.load(catalog, inventory_root, manifest_file, policy)?
  let result = plan.explain(captured, producer, consumer)
  let related = values.field(result, "related") is true
  if machine {
    print (codec.encode("json", result)?)
  } else {
    if ! related {
      print f"{consumer} does not consume {producer} through any recorded relationship"
      let opportunities = values.field(result, "substitution_only").require(List[Str])?
      if ! opportunities.is_empty() {
        print f"substitution opportunity only, not consumption: {opportunities.join(", ")}"
      }
    }

    let paths = values.field(result, "paths").require(List[List[values.Object]])?
    for index, route in paths {
      print f"path {index + 1}:"
      for edge in route {
        let left = values.text(edge, "provider") ?? ""
        let right = values.text(edge, "consumer") ?? ""
        let kind = values.text(edge, "kind") ?? ""
        let status = values.text(edge, "status") ?? ""
        let product = values.text(edge, "product") ?? ""
        let revision = values.text(edge, "resolved")
        let pinned = if revision == null { "" } else { " pinned " + revision }
        let clauses = values.field(edge, "conditions").require(List[Str])?
        let when_clause = if clauses.is_empty() { "" } else { " when " + clauses.join(" or ") }
        let input = values.table(edge, "evidence")?
        print f"  {left} -> {right} [{kind}, {status}] {product}{pinned}{when_clause}: {values.text(input, "path") ?? ""} {values.text(input, "locator") ?? ""}"
      }
    }

    for edge in values.rows(result, "canary")? {
      print f"canary: {values.text(edge, "consumer") ?? ""} qualifies {values.text(edge, "provider") ?? ""} candidates: {values.text(edge, "reason") ?? ""}"
    }
  }

  exit 1 unless related
  Ok()
}

cli main check(
  plan_file: Path,
  evidence_file: Path,
  manifest_file = p"fleet/upgrades.toml",
  catalog = catalog_file(),
  inventory_root = p"fleet/dependencies/v1",
  baseline_file = "",
  machine = false,
) [fs, process, env, time, error, io] with {
  name: "upgrades check",
  help: reference.upgrades_check_page + "\n\nFull reference: repomod -h",
  parameters: {
    plan_file: {
      form: "--plan PATH",
    },
    evidence_file: {
      form: "--evidence PATH",
    },
    manifest_file: {
      form: "--manifest PATH",
    },
    inventory_root: {
      form: "--inventory PATH",
    },
    baseline_file: {
      form: "--baseline PATH",
    },
    machine: {
      form: "--json",
    },
  },
} {
  let policy = read_manifest(manifest_file)?
  let captured = inventory.load(catalog, inventory_root, manifest_file, policy)?
  let document = codec.read("json", plan_file)?.require(values.Object)?
  let records = codec.read("json", evidence_file)?.require(values.Object)?
  var baseline_input: values.Object? = null
  if baseline_file != "" {
    baseline_input = baseline.load(fp"{baseline_file}")?
  }

  let result = evidence.check(document, records, captured.fingerprints, baseline_input)?
  if machine {
    print (codec.encode("json", result)?)
  } else {
    for key in ["stale_inputs", "record_problems"] {
      for item in values.field(result, key).require(List[Str])? {
        io.write_stderr(f"error: {item}\n")
      }
    }

    for action in values.rows(result, "actions")? {
      let id = values.field(action, "id").require(Str)?
      let reached = values.field(action, "reached").require(List[Str])?
      let last = if reached.is_empty() { "nothing" } else { reached[-1] }
      let next = values.text(action, "next") ?? "done"
      print f"{id}: reached {last}; next {next}"
      for reason in values.field(action, "problems").require(List[Str])? {
        print f"  problem: {reason}"
      }
    }

    let eligible = values.field(result, "eligible").require(List[Str])?
    print ("eligible: " + (if eligible.is_empty() { "none" } else { eligible.join(", ") }))
  }

  exit 1 unless values.field(result, "ok") is true
  Ok()
}

cli main plan(
  manifest_file = p"fleet/upgrades.toml",
  catalog = catalog_file(),
  inventory_root = p"fleet/dependencies/v1",
  baseline_file = "",
  targets: List[Str] = [],
  repos: List[Str] = [],
  platform = "",
  discover = false,
  machine = false,
) [fs, process, env, time, error, io] with {
  name: "upgrades plan",
  help: reference.upgrades_plan_page + "\n\nFull reference: repomod -h",
  parameters: {
    manifest_file: {
      form: "--manifest PATH",
    },
    inventory_root: {
      form: "--inventory PATH",
    },
    baseline_file: {
      form: "--baseline PATH",
    },
    targets: {
      form: "--target TARGET",
    },
    repos: {
      form: "--repo REPO",
    },
    machine: {
      form: "--json",
    },
  },
} {
  let result = try {
    fail "--discover needs --baseline" when discover and baseline_file == ""
    let policy = read_manifest(manifest_file)?
    let captured = inventory.load(catalog, inventory_root, manifest_file, policy)?
    if ! [item for item in captured.diagnostics if item.level == "error"].is_empty() {
      print_diagnostics(captured.diagnostics)
      exit 1
    }

    var baseline_input: values.Object? = null
    if baseline_file != "" {
      baseline_input = baseline.load(fp"{baseline_file}")?
    }

    var candidates = [plan.parse_target(raw)? for raw in targets]
    if discover and baseline_input != null {
      let parent = catalog.parent()
      let image = codec.read("toml", fp"{parent}/policy/owned-tools-image.toml")?.require(values.Object)?
      let reference = values.field(image, "reference").require(Str)?
      let digest = values.field(image, "digest").require(Str)?
      let explicit = set.from([candidate.node for candidate in candidates])
      let discovered = plan.discover(captured, policy, baseline_input, reference, digest)?
      candidates = [@candidates, @[candidate for candidate in discovered if ! (candidate.node in explicit)]]
    }

    let selected = set.from([repo.lower() for repo in repos])
    if ! selected.is_empty() {
      candidates = [
        candidate
        for candidate in candidates
        if (captured.repositories.get(candidate.node) ?? candidate.node.split("#")[0]).lower() in selected
      ]
    }

    let target_platform = if platform == "" { null } else { platform }
    plan.build(captured, policy, baseline_input, candidates, target_platform)?
  }
  if let Err(problem) = result {
    io.write_stderr(f"upgrades: {problem.message}\n")
    exit 1
  }

  let document = result?
  if machine {
    print (codec.encode("json", document)?)
  } else {
    render(document)
  }

  let actions = values.rows(document, "actions")?
  exit 1 when ! actions.is_empty() and [action for action in actions if values.field(action, "status") is "eligible" or values.field(
    action,
    "status",
  ) is "waiting"].is_empty()
  Ok()
}
