type Options = {
  mode: Str,
  verbose: Bool,
  archive_path: Str?,
  strip: Int,
  members: List[Str],
}

proc parse(argv: List[Str]) -> Options {
  var opts: Options = Options(mode: "", verbose: false, archive_path: null, strip: 0, members: [])
  for word in argv {
    if ! word.starts_with("-") {
      opts.members += [word]
      continue
    }
    match word {
      "-v" => opts.verbose = true
      "-c" => opts.mode = "create"
      "-f-" => opts.archive_path = if word == "-f-" { null } else { word }
      "-fx" => opts.archive_path = "x.tar"
      "-s" => {
        opts.strip = 2
      }
      else => opts.members += [f"unknown {word}"]
    }
  }
  opts
}

let parsed = parse(["-v", "a", "-c", "-fx", "-s", "b", "-q"])
print $parsed.mode $parsed.verbose $parsed.strip
print ${parsed.archive_path ?? "stdout"}
print ${parsed.members.join(",")}
let piped = parse(["-fx", "-f-"])
print ${piped.archive_path ?? "stdout"}
