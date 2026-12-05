let outcome = within 100ms {
  with root = fs.tempdir()? {
    p"location".write(root.host_path()?.display())
    time.sleep(30s)
  }
}
print ${outcome is Err(is Timeout)}
let saved = p"location".read_text()?
print ${fp"{saved}".exists()?}
p"location".remove()?
