pure label(code: Int) -> Str {
  match code {
    0 => return "ok"
    else => {
      let detail: Str = f"exit {code}"
      return detail # retain this comment
    }
  }
}
