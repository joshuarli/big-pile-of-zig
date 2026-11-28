# Only a final top-level call counts as calling `main`; this one is not
# final, so `main` runs twice.
proc main() {
  print "main"
}
main()
print "after"
