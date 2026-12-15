proc kind(path: Path) [fs] -> Str {
  match fs.stat(path) {
    Ok(found) => found.kind
    Err(_) => if f"{path}".ends_with("a") { "A" } else if f"{path}".ends_with("b") { "B" } else { "?" }
  }
}
print kind(p"/")
print kind(p"/nonexistent-zxsh-a")
print kind(p"/nonexistent-zxsh-b")
print kind(p"/nonexistent-zxsh-c")
