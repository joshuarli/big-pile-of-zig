p"item".write("shared")?
run sh -c "COPYFILE_DISABLE=1 tar --format ustar -cf archive.tar item && gzip -n -c archive.tar > archive.tar.gz"
proc exercise(n: Int) [fs, process, error] -> Result[Bool] {
    with root = fs.tempdir()? {
        root.write(p"file", b"owned")?
        assert root.read_bytes(p"file")? == b"owned"
    }
    with db = sqlite.memory()? {
        let row = db.query("SELECT ? AS value", [n])?
        assert row.rows[0][0] == n
    }
    let entries = archive.list(p"archive.tar.gz", .Tar)?.collect()
    assert entries.len() == 1
    let child = spawn run /bin/true ?
    let status = wait child ?
    return Ok(status.ok)
}
let outcomes = [1, 2, 3, 4] |> par-map(jobs: 4) { |n| exercise(n)? }
assert outcomes == [true, true, true, true]
p"archive.tar".remove()?
p"archive.tar.gz".remove()?
print "four workers completed"
