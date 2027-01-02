proc probe(tool: Str, command: List[Str], extra: List[Str]) {
  run @command --bogus
  run sha256sum @extra --bogus
  run sha256sum (tool) --bogus
  run other --bogus
}
proc main() {}
