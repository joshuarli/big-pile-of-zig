proc probe(options) {
  let overlay = if options.name == "" { {XSH_JOIN_PROBE: options.name} } else { {} }
  let _ = overlay
}
