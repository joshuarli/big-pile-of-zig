error TarError = Invalid

proc load(source: Path) [fs, error] -> Result[Bytes] {
  let raw = source.read_bytes() ?? { |failure| return Err(TarError.Invalid(f"cannot open: {failure.message}")) }
  Ok(raw)
}

proc stat_size(source: Path) [fs, error] -> Result[Int] {
  let info = fs.stat(source, follow_symlinks: false) ?? { |failure| fail f"cannot stat: {failure.message}" }
  Ok(info.size)
}

proc sizes(paths: List[Path]) [fs, error] -> List[Int] {
  var found: List[Int] = []
  for source in paths {
    let data = source.read_bytes() ?? { |failure|
      print f"skip {failure.message}"
      continue
    }
    found += [data.len()]
  }
  found
}

let dir = p"/nonexistent-bpoz252"
let present = p"/dev/null"
print ${load(present)?.len()}
match load(fp"{dir}/missing") {
  Ok(data) => print ${data.len()}
  Err(failure) => {
    if let TarError.Invalid {message} = failure {
      print f"invalid {message.byte_len() > 0}"
    }
  }
}
print ${stat_size(present)?}
print ${stat_size(fp"{dir}/missing") is Err(_)}
print ${sizes([present, fp"{dir}/missing", present]).len()}
