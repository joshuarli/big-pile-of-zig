##! Check and repair Python versions in managed CI workflows.

use finding
use workflows

type Rewrite = {value: Str?, versions: List[Str], fixable: Bool}

type Scalar = {version: Str, quote: Str}

type Field = {indent: Int, value: Str, prefix: Str}

type Row = {start: Int, end: Int}

type Seen = {signature: List[Str], changed: Bool}

const id = "python-standard"

pure rstrip(text: Str) -> Str { rx"(?u)\s+$".replace(text, with: "") }

pure lines_keepends(source: Str) -> List[Str] {
  let chars = [char for char in source]
  var start = 0
  var index = 0
  let rows = collect {
    while index < chars.len() {
      if chars[index] in ["\n", "\r", "\u{b}", "\u{c}", "\u{1c}", "\u{1d}", "\u{1e}", "\u{85}", "\u{2028}", "\u{2029}"] {
        if chars[index] == "\r" and index + 1 < chars.len() and chars[index + 1] == "\n" { index += 1 }
        yield chars[start..index + 1].join("")
        start = index + 1
      }

      index += 1
    }

    yield chars[start..].join("") when start < chars.len()
  }
  rows
}

pure comment(value: Str) -> List[Str] {
  let chars = [char for char in value]
  var quote = ""
  for index, char in chars {
    if char in ["'", "\""] {
      if quote == "" { quote = char } else if quote == char { quote = "" }
    } else if char == "#" and quote == "" and (index == 0 or rx"(?u)^\s$".matches(chars[index - 1])) {
      return [rstrip(chars[..index].join("")), chars[index..].join("")]
    }
  }

  [rstrip(value), ""]
}

pure normalize_number(value: Str) -> Str {
  var result = value
  while result.count_chars() > 1 and result.starts_with("0") { result = result[1..] }
  if result == "" { "0" } else { result }
}

pure version_key(version: Str) -> Str {
  let parts = version.split(".")
  normalize_number(parts[1]) + "." + (if parts.len() > 2 { normalize_number(parts[2]) } else { "0" })
}

pure legacy(version: Str) -> Bool {
  let minor = normalize_number(version.split(".")[1])
  minor.count_chars() < 2 or (minor.count_chars() == 2 and minor < "15")
}

pure old_versions(value: Str) -> List[Str] {
  let pattern = rx"(?u)(?<![0-9.])3\.[0-9]+(?:\.[0-9]+)?(?![0-9.])"
  var result = []
  for item in pattern.find(value) { if legacy(item.text) and item.text not in result { result += [item.text] } }
  result
}

pure scalar(value: Str) -> Scalar? {
  let pattern = rx"""^[ \t]*(['"]?)(3\.[0-9]+(?:\.[0-9]+)?)()[ \t]*\z"""
  return null unless pattern.matches(value)
  let groups = pattern.captures(value)
  Scalar(version: groups[2], quote: groups[1])
}

pure rewrite_value(value: Str) -> Rewrite {
  let parts = comment(value)
  let body = parts[0]
  let trailing_comment = parts[1]
  let flow = rx"^([ \t]*)\[([^]]*)\]([ \t]*)\z"
  if flow.matches(body) {
    let fields = flow.captures(body)
    let values: List[Scalar] = collect {
      for item in fields[2].split(",") {
        guard let parsed = scalar(item) else {
          let versions = old_versions(body)
          return Rewrite(value: null, versions:, fixable: versions.is_empty())
        }
        yield parsed
      }
    }
    var versions = []
    for item in values { if legacy(item.version) and item.version not in versions { versions += [item.version] } }
    return Rewrite(null, [], true) when versions.is_empty()
    var rendered = []
    var seen = []
    for item in values {
      let version = if legacy(item.version) { "3.15" } else { item.version }
      let key = version_key(version)
      continue when key in seen
      seen += [key]
      rendered += [item.quote + version + item.quote]
    }

    let suffix = if trailing_comment == "" { "" } else { " " + trailing_comment }
    return Rewrite(fields[1] + "[" + rendered.join(", ") + "]" + fields[3] + suffix, versions, true)
  }

  if let parsed = scalar(body) {
    return Rewrite(null, [], true) unless legacy(parsed.version)
    let leading = rx"(?u)^\s*".find(body)[0].text
    let trailing = rx"(?u)\s*$".find(body)[0].text
    let suffix = if trailing_comment == "" { "" } else { " " + trailing_comment }
    return Rewrite(leading + parsed.quote + "3.15" + parsed.quote + trailing + suffix, [parsed.version], true)
  }

  let versions = old_versions(body)
  Rewrite(value: null, versions:, fixable: versions.is_empty())
}

pure field(line: Str) -> Field? {
  let pattern = rx"(?iu)^( *)(?:- +)?python-version[ \t]*:[ \t]*(.*?)(?:\r?\n)?\z"
  return null unless pattern.matches(line)
  let captures = pattern.captures(line)
  let prefix = rx"(?iu)^ *(?:- +)?python-version[ \t]*:[ \t]*".find(line)[0].text
  Field(indent: captures[1].count_chars(), value: captures[2], prefix:)
}

pure indent(line: Str) -> Int { line.count_chars() - rx"^ *".replace(line, with: "").count_chars() }

pure block_versions(lines: List[Str], index: Int, key_indent: Int) -> List[Str] {
  var result = []
  let item = rx"(?u)^ +-[ \t]*([^\r\n]+)"
  for line in lines[index + 1..] {
    break when line.trim() != "" and indent(line) <= key_indent
    continue unless item.matches(line)
    let versions = old_versions(comment(item.captures(line)[1])[0])
    for version in versions { if version not in result { result += [version] } }
  }

  result
}

pure matrix_groups(lines: List[Str]) -> List[List[Row]] {
  let matrix_pattern = rx"(?u)^( *)matrix[ \t]*:[ \t]*(?:#.*)?(?:\r?\n)?\z"
  let include_pattern = rx"(?u)^( +)include[ \t]*:[ \t]*(?:#.*)?(?:\r?\n)?\z"
  let row_pattern = rx"(?u)^( +)-[ \t]+"
  var groups: List[List[Row]] = []
  for matrix_index, line in lines {
    continue unless matrix_pattern.matches(line)
    let matrix_indent = matrix_pattern.captures(line)[1].count_chars()
    var include_index = -1
    var include_indent = 0
    for index in range(matrix_index + 1, lines.len()) {
      let candidate = lines[index]
      break when candidate.trim() != "" and indent(candidate) <= matrix_indent
      if include_pattern.matches(candidate) {
        include_index = index
        include_indent = include_pattern.captures(candidate)[1].count_chars()
        break
      }
    }

    continue when include_index < 0
    var start = -1
    var row_indent = -1
    let rows: List[Row] = collect {
      for index in range(include_index + 1, lines.len()) {
        let candidate = lines[index]
        let spaces = indent(candidate)
        if candidate.trim() != "" and spaces <= include_indent {
          if start >= 0 {
            yield Row(start:, end: index)
            start = -1
          }

          break
        }

        continue unless row_pattern.matches(candidate)
        let current = row_pattern.captures(candidate)[1].count_chars()
        continue when current <= include_indent
        if start < 0 {
          start = index
          row_indent = current
        } else if current == row_indent {
          yield Row(start:, end: index)
          start = index
        }
      }

      yield Row(start:, end: lines.len()) when start >= 0
    }
    if ! rows.is_empty() { groups += [rows] }
  }

  groups
}

pure deduplicate(lines: List[Str], changed: Set[Int]) -> List[Str] {
  var removals: Set[Int] = set.from([])
  for group in matrix_groups(lines) {
    var seen: List[Seen] = []
    for row in group {
      let signature = [line.trim() for line in lines[row.start..row.end] if line.trim() != ""]
      let was_changed = ! [index for index in range(row.start, row.end) if index in changed].is_empty()
      let previous = [entry for entry in seen if entry.signature == signature]
      if previous.is_empty() {
        seen += [Seen(signature:, changed: was_changed)]
      } else if was_changed or previous[0].changed {
        removals = set.from([@removals.to_list(), @[index for index in range(row.start, row.end)]])
      }
    }
  }

  collect { for index, line in lines { yield line when index not in removals } }
}

## Rewrite supported scalar and flow-list CI versions while retaining line endings.
export pure rewrite(source: Str) -> Str {
  var lines = lines_keepends(source)
  var changed: Set[Int] = set.from([])
  for index in range(lines.len()) {
    guard let item = field(lines[index]) else { continue }
    let updated = rewrite_value(item.value)
    continue when updated.value == null
    let newline = if lines[index].ends_with("\r\n") { "\r\n" } else if lines[index].ends_with("\n") { "\n" } else { "" }
    lines[index] = item.prefix + updated.value + newline
    changed = set.from([@changed.to_list(), index])
  }

  deduplicate(lines, changed).join("")
}

## Report workflow Python versions below the fleet's 3.15 floor.
export proc check(root: Path, repository: Str, tags: List[Str]) [fs, error] -> Result[List[finding.Finding], Error] {
  let files = workflows.files(root, repository, id, "fork" in tags)?
  var rows = files.problems
  var sources: Map[Str, Str] = {}
  for relative in files.paths {
    let text = (root / relative).read_text()
    if let Err(problem) = text {
      rows += [finding.finding(repository, id, relative, f"cannot read workflow: {problem.message}", "operational")]
      continue
    }

    sources = sources.set(relative, text?.replace("\r\n", with: "\n").replace("\r", with: "\n"))
  }

  for relative in files.paths {
    guard let text = sources.get(relative) else { continue }
    let lines = lines_keepends(text)
    for index, line in lines {
      guard let item = field(line) else { continue }
      let decoded = rewrite_value(item.value)
      var versions = decoded.versions
      var fixable = decoded.fixable
      if versions.is_empty() {
        if item.value.trim() == "" { versions = block_versions(lines, index, item.indent) }
        fixable = false
      }

      continue when versions.is_empty()
      let suffix = if fixable { "" } else { "; update this workflow manually" }
      let message = f"line {index + 1}: Python CI versions below 3.15: {versions.join(", ")}{suffix}"
      rows += [finding.finding(repository, id, relative, message, "violation", fixable)]
    }
  }

  Ok(rows)
}

## Plan supported workflow version changes without changing repository files.
export proc plan(root: Path, repository: Str, tags: List[Str]) [fs, error] -> Result[Map[Str, Str], Error] {
  let files = workflows.files(root, repository, id, "fork" in tags)?
  var result: Map[Str, Str] = {}
  for relative in files.paths {
    let source = (root / relative).read_text() ?? { fail f"cannot read workflow {relative}: {.message}" }
    let normalized = source.replace("\r\n", with: "\n").replace("\r", with: "\n")
    let updated = rewrite(normalized)
    if updated != normalized { result = result.set(relative, updated) }
  }

  Ok(result)
}
