p"item".write(b"\x00")?
run touch -t 200001010000 item
archive.create(p"output.tar.gz", p".", [p"item"], .Tar)?
print ${p"output.tar.gz".read_bytes()?.len()}
p"output.tar.gz".remove()?
