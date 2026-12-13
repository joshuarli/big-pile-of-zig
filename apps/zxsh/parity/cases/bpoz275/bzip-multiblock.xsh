let fixture = """
import bz2
import random
from pathlib import Path
first = random.Random(12).randbytes(405001)
second = random.Random(13).randbytes(130003)
Path("archive.bz2").write_bytes(bz2.compress(first, 1) + bz2.compress(second, 1))
Path("expected").write_bytes(first + second)
"""
run python3 -I -c $fixture
archive.decompress(p"archive.bz2", p"decoded")?
let bytes_out = p"decoded".read_bytes()?
assert bytes_out == p"expected".read_bytes()?
print ${bytes_out.len()}
