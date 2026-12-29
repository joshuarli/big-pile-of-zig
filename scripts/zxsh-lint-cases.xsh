#!/usr/bin/env xsh
# Check the stored answers with a Rust xsht, or regenerate them with --update.

pure newlines(source: Str) -> Str {
  source.replace("\r\n", with: "\n").replace("\r", with: "\n")
}

pure without_final_lfs(source: Str) -> Str {
  rx"\n+$".replace(source, with: "")
}

pure findings(output: Str) -> List[Str] {
  let lines = output.split("\n")
  let found: List[Str] = collect {
    for i in range(lines.len() - 1) {
      let header = rx"^(warn|err|note)\[(.*?)\]: ".captures(lines[i])
      let position = rx"(\d+:[^:]*)$".captures(lines[i + 1])
      yield f"{header[2]} {position[1]}" when ! header.is_empty() and ! position.is_empty()
    }
  }
  found |> sort
}

proc answers(oracle: Path, script: Str, old: List[Str]) -> Result[List[Str]] {
  let modules = script.split("\n+++ ")
  var names = ["case.xsh"]
  var sources: Map[Str] = {"case.xsh": modules[0] + "\n"}
  for i in range(1, modules.len()) {
    let module_parts = modules[i].split("\n", maxsplit: 1)
    let name = module_parts[0]
    if let Err(_) = sources.get(name) {
      names += [name]
    }

    sources[name] = module_parts[1] + "\n"
  }

  let root = fs.tempdir()?
  let cwd = root.host_path()?
  let parts: List[Str] = collect {
    for part in old {
      let head = part.split("\n", maxsplit: 1)[0]
      if head == "text" {
        var text = newlines(root.read_text(p"case.xsh")?)
        for i in range(1, names.len()) {
          let name = names[i]
          text += f"+++ {name}\n" + newlines(root.read_text(fp"{name}".require()?)?)
        }

        yield if text == script + "\n" { "text" } else { "text\n" + without_final_lfs(text) }
        continue
      }

      for name in names {
        root.write(fp"{name}".require()?, sources[name])
      }

      let kind = head.split(" ", maxsplit: 1)[0]
      let argv0 = oracle.display()
      let argv = match kind {
        "check" => [argv0, "check", "case.xsh"],
        "lint" => [argv0, "lint", "case.xsh"],
        "fix" => [argv0, "lint", "--fix", "case.xsh"],
        else => { fail f"unknown lint answer kind: {kind}" },
      }
      let result = process.capture(process.command_argv(oracle, argv, cwd:))?
      let code = if result.status.signaled() {
        -result.status.signal_number()?
      } else {
        result.status.exit_code()?
      }
      let output = newlines(result.stdout as Str) + "\n" + newlines(result.stderr as Str)
      yield [f"{kind} {code}", @findings(output)].join(separator: "\n")
    }
  }
  Ok(parts)
}

proc check_answers(oracle_path: Path, update: Bool) [fs, process, error, io] -> Result[Int] {
  let oracle = oracle_path.resolve_lenient()?
  let here = module.path().require(Path)?
  let cases_path = fp"{here.parent().parent()}/apps/zxsh/src/lint_cases.txt"
  let fixture = newlines(cases_path.read_text()?) |> without_final_lfs(_)
  let text = if fixture.starts_with("=== ") { fixture.byte_slice(4) } else { fixture }
  let cases = text.split("\n=== ")
  var differ = 0
  let written: List[Str] = collect {
    for case in cases {
      let named = case.split("\n", maxsplit: 1)
      let name = named[0]
      let parts = named[1].split("\n--- ")
      let script = parts[0]
      let old = [parts[i] for i in range(1, parts.len())]
      let new = answers(oracle, script, old)?
      for i in range(old.len()) {
        if without_final_lfs(old[i]) != new[i] {
          differ += 1
          print f"=== {name}\n- {old[i]}\n+ {new[i]}"
        }
      }

      yield [f"{name}\n{script}", @new].join(separator: "\n--- ") when update
    }
  }
  if update {
    cases_path.write("=== " + written.join(separator: "\n=== ") + "\n")
  }

  print f"zxsh-lint-cases: {cases.len()} cases, {differ} answers differ"
  Ok(if differ != 0 and ! update { 1 } else { 0 })
}

cli main(xsht: Path, update = false) [fs, process, error, io] with {
  name: "zxsh-lint-cases",
  help: "Usage: xsh scripts/zxsh-lint-cases.xsh [--update] XSHT\n\nCompare stored lint answers with a Rust xsht. Report differences and exit 1.\nWith --update, write its answers instead.",
  parameters: {
    xsht: {
      form: "XSHT",
    },
  },
} {
  match check_answers(xsht, update) {
    Ok(status) => exit status
    Err(failure) => {
      eprint f"zxsh-lint-cases: {failure.message}"
      exit 1
    }
  }
}
