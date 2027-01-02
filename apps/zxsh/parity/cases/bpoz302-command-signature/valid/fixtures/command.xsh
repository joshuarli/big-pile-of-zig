proc main() {
  run sha256sum -bc --quiet --check -- --not-a-flag
}
