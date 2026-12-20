proc unpack(data: Bytes, dest: Path) -> Result[Str] {
  archive.extract(data, dest, format: .Tar, compression: .Gzip, members: [p"APKINDEX"])?
  (dest / "APKINDEX").read_text()
}
proc collide(source: Path, dest: Path) -> Result[Unit, ArchiveError] {
  archive.extract(source, dest, .Tar)
}
tempdir dir {
  fp"{dir}/APKINDEX".write("pkg")
  fp"{dir}/extra".write("other")
  let location = fp"{dir}/items.tar.gz"
  archive.create(location, dir, [p"APKINDEX", p"extra"], .Tar, compression: .Gzip)?
  let data = location.read_bytes()?
  let values = [1, 2] |> par-map(jobs: 2) { |i|
    let dest = fp"{dir}/out-{i}"
    unpack(data, dest)?
  } |> collect()
  assert values == ["pkg", "pkg"]
  assert ! fp"{dir}/out-1/extra".exists()?
  let failures = [1, 2] |> par-map(jobs: 2) { |i| collide(location, fp"{dir}/out-{i}") } |> collect()
  assert failures[0] is Err(_)
  assert failures[1] is Err(_)
}
