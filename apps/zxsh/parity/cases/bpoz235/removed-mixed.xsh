proc publish(name: Str) [fs, error] {
  fs.write(name, "value")
  fs.mkdir build
}
