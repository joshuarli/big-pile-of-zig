proc write_body(root: FsRoot, body: Union[Str, Bytes]) [fs, error] {
  root.write(p"out", body)
}
