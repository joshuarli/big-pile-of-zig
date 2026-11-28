proc build() {
  run sh -c "echo building; exit 5"
}
run true
build()
