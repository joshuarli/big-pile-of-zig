proc show(label: Str, outcome: Result[Unit, ArchiveError]) [io] {
    match outcome {
        Ok(_) => print f"{label}: ok"
        Err(e) => print f"{label}: {e.message}"
    }
}
run sh -c "dd if=/dev/zero bs=65536 count=24 2>/dev/null | gzip -n > zeros.gz && gzip -n < /dev/null >> zeros.gz"
show("valid", archive.decompress(p"zeros.gz", p"result"))
let truncated = p"zeros.gz".read_bytes()?
p"cut.gz".write(truncated[..truncated.len() - 4])?
p"keep".write("original")?
show("truncated", archive.decompress(p"cut.gz", p"keep", collision: .Replace))
print (p"keep".read_text()?)
run sh -c "wc -c < result | tr -d ' '; find . -name '.xsh-archive-out-*'"
