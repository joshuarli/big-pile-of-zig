proc refused() [net, error] {
  let _ = syntax.inspect("", false)
  let _ = syntax.inspect(source: "", include_groups: false)
}
