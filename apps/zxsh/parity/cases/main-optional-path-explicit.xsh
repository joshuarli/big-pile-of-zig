proc main(source: Path? = null) [io] {
  if source != null {
    print source.display()
  } else {
    print "no source"
  }
}
main(@args)?
