use kinds as k

error FetchError = Usage | Rejected(url: Str, status: Int)

pure fetch(step: Int) -> Result[k.Kind, FetchError] {
  return Err(.Usage("bad flag")) when step == 0
  return Err(.Rejected(url: "u", status: 503)) when step == 1
  return Ok(.Tree(2)) when step == 2
  Ok(.Binary)
}

proc broad(step: Int) -> Result[k.Kind] {
  fetch(step)
}

pure describe(step: Int) -> Str {
  match fetch(step) {
    Err(FetchError.Usage {message}) => f"usage: {message}"
    Err(FetchError.Rejected {url, status}) => f"{url} {status}"
    Ok(k.Tree(depth)) => f"tree {depth}"
    Ok(k.Binary | k.File) => "plain"
    else => "other"
  }
}

for step in range(4) {
  print describe(step)
  let kind = fetch(step) ?? .File
  let label = match kind {
    k.File | k.Binary => "leaf"
    k.Tree(_) => "tree"
  }
  print $label (kind is k.Binary) (fetch(step) is Err(FetchError.Usage))
  match broad(step) {
    Err(FetchError.Usage {message}) => print f"broad usage {message}"
    else => print "broad other"
  }
}
