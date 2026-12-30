#!/usr/bin/env python3
"""Authenticate the immediately preceding package API discovery HOLD."""
import hashlib
import pathlib
import sys
import zipfile
p, expected = map(pathlib.Path, sys.argv[1:])
b = p.read_bytes()
assert len(b) == 28711
assert hashlib.sha256(b).hexdigest() == "735082c438728385f48edbf0d154c35fdeb6aec48ea4866754a42e8664409002"
want = expected.read_bytes()
assert hashlib.sha256(want).hexdigest() == "e27cd32eb97b4a5bcc689f587b8ceca212a8390ea0c736d014b0ed3a4b450bca"
assert len(want.splitlines()) == len(set(want.splitlines())) == 56
with zipfile.ZipFile(p) as z:
    assert z.testzip() is None and len(z.namelist()) == len(set(z.namelist())) == 62
    read = z.read
    assert read("source.txt") == "driver=a8e17fbc10ed5914ab7cdd2cb04728adb73d4e72\ncandidate=ba4ddb5f02884d35f35d7cf3ce1c09923f7efce8\ncandidate_tree=c66d4bbca7f14184d7c68d4828ec6813871ff0b0\nprevious_source=754b4ca2af2cda8dbcdab51804a6cce9082c151a\nprevious_tree=8c2b37d06a3f2b4053921ea546f14adcab5f0a58\nprovider_source=898d18a2ad74be39c0372e2a4928562a5d9a0a58\nprovider_tree=b3a0dc27bbff72f4d00635f33e2de2987ea9f044\n".encode()
    for n in ("prior.expected.steps", "stable-candidate.steps", "stable-candidate.unique-steps"):
        assert read(n) == want
    for n in ("stable-candidate-inventory", "stable-inventory-compare", "dev-aro-fetch", "dev-translate-fetch"):
        assert read(n + ".exit") == b"0\n"
    assert read("prior-provider-admission.txt") == b"prior provider receipts verified; exact 56 stable package IDs retained; no fixture rerun\n"
    assert read("prior-discovery-admission.txt") == b"previous discovery independently authenticated: stable56, donor seeds, six-error dev HOLD; no package pass\n"
    assert read("development.build-help.exit") == b"0\n"
    assert b"(unavailable due to build.zig compilation failure)" in read("development.build-help")
    assert read("development-inventory.exit") == read("container.exit") == read("driver.exit") == b"1\n"
    assert read("disposition") == b"HOLD\n"
    err = read("development.build-help.err")
    assert hashlib.sha256(err).hexdigest() == "1d6229379bf67e2d6c2ff332515f05576687ce9abf09f5dcc42dd2e4cbc47d0e"
    assert err.count(b": error:") == 1
    assert b"tables.link_data_sections = true;" in err
    assert read("dev-aro-fetch.out") == b"aro-0.2.0-dev-zsf.3-JSD1QqUaOgBWxRm3QCfVPv0vuSN5mIDDDzx_ykLGQyp9\n"
    assert read("dev-translate-fetch.out") == b"translate_c-3.0.0-dev.5-Q_BUWrNrBwAUdJRx9GiviM-EpTLd5J3WfRCBdKTnevvD\n"
print("previous package API discovery authenticated: stable56, both donor seeds, one section-field dev HOLD")
