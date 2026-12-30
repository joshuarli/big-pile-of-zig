#!/usr/bin/env python3
"""Authenticate the immediately preceding unsuccessful discovery, not a new fixture."""
import hashlib
import pathlib
import sys
import zipfile

p, expected = map(pathlib.Path, sys.argv[1:])
b = p.read_bytes()
assert len(b) == 28301
assert hashlib.sha256(b).hexdigest() == "142231c7dba284332a8fa38345ee3cd6c0e22a04218d95ea047a7cf4860dfc3e"
want = expected.read_bytes()
assert hashlib.sha256(want).hexdigest() == "e27cd32eb97b4a5bcc689f587b8ceca212a8390ea0c736d014b0ed3a4b450bca"
assert len(want.splitlines()) == len(set(want.splitlines())) == 56
with zipfile.ZipFile(p) as z:
    assert z.testzip() is None and len(z.namelist()) == len(set(z.namelist())) == 61
    read = z.read
    assert read("source.txt") == b"driver=42d19f6ad5487be15c6206bbc77e3a09f7e62211\ncandidate=754b4ca2af2cda8dbcdab51804a6cce9082c151a\ncandidate_tree=8c2b37d06a3f2b4053921ea546f14adcab5f0a58\nprovider_source=898d18a2ad74be39c0372e2a4928562a5d9a0a58\nprovider_tree=b3a0dc27bbff72f4d00635f33e2de2987ea9f044\n"
    for n in ("prior.expected.steps", "stable-candidate.steps", "stable-candidate.unique-steps"):
        assert read(n) == want
    for n in ("stable-candidate-inventory", "stable-inventory-compare", "dev-aro-fetch", "dev-translate-fetch"):
        assert read(n + ".exit") == b"0\n"
    assert read("development.build-help.exit") == b"0\n"
    assert b"(unavailable due to build.zig compilation failure)" in read("development.build-help")
    assert read("development-inventory.exit") == read("container.exit") == read("driver.exit") == b"1\n"
    assert read("disposition") == b"HOLD\n"
    err = read("development.build-help.err")
    assert hashlib.sha256(err).hexdigest() == "02ace8198a2dd2b0f69168bcf6e5c1a3b1cd4fad1963ab38ba1d2ff987142a7f"
    assert err.count(b": error:") == 6
    assert read("dev-aro-fetch.out") == b"aro-0.2.0-dev-zsf.3-JSD1QqUaOgBWxRm3QCfVPv0vuSN5mIDDDzx_ykLGQyp9\n"
    assert read("dev-translate-fetch.out") == b"translate_c-3.0.0-dev.5-Q_BUWrNrBwAUdJRx9GiviM-EpTLd5J3WfRCBdKTnevvD\n"
print("previous discovery independently authenticated: stable56, donor seeds, six-error dev HOLD; no package pass")
