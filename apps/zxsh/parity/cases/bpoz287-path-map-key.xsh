var sizes: Map[Path, Int] = {"etc/hosts": 3}
sizes["etc/passwd"] = 5
assert sizes["etc/passwd"] == 5
assert "etc/hosts" in sizes
assert "etc/shadow" not in sizes
assert (sizes.get("etc/passwd") ?? 0) == 5
