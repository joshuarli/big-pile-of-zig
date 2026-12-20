let flag = rx"(?u)(?<!\S)--prerelease\b"
assert flag.matches("gh --prerelease")
assert ! flag.matches("no--prerelease")
assert ! flag.matches(" --prereleasefoo")
let target = rx"""(?u)--target\s+["']?(?:\$\{?GITHUB_SHA\}?|\$\{\{\s*github\.sha\s*\}\})["']?(?=\s|$)"""
assert target.matches("--target $GITHUB_SHA")
assert target.matches(r"--target ${{ github.sha }} more")
assert ! target.matches("--target $GITHUB_SHAX")
let rule = rx"(?u)^([^:=#\s][^:=#]*?)\s*(::?)(?!=)(.*)$"
assert rule.captures("test: dep") == ["test: dep", "test", ":", " dep"]
assert ! rule.matches("name:=value")
let names = rx"(?u)^([A-Za-z0-9_./%-][^:]*?)\s*:(?!/=)([^=]*)$"
assert names.captures("name: stuff") == ["name: stuff", "name", " stuff"]
assert ! names.matches("name:/=stuff")
let versions = rx"(?u)(?<![0-9.])3\.[0-9]+(?:\.[0-9]+)?(?![0-9.])"
assert [v.text for v in versions.find("v3.11.1 13.4 .3.4 3.12")] == ["3.11.1", "3.12"]
