##! Admit the qualification image by immutable donor and normalized APK identity.
##! Historical Docker config IDs are not input identities.

proc invalid(message: Str) -> Error {
  error.failure(f"qualification-image-identity: {message}")
}

proc package_inventory(database: Str) -> Result[Str, Error] {
  var rows: Map[Str] = {}
  for stanza in database.split("\n\n") {
    continue when stanza.is_empty()
    var fields: Map[Str] = {}
    for line in stanza.split("\n") {
      if line.starts_with("P:") or line.starts_with("V:") or line.starts_with("A:") or line.starts_with("C:") {
        let key = line[0..1]
        let value = line[2..line.byte_len()]
        if value.is_empty() or "\t" in value or key in fields.keys() {
          return Err(invalid(f"duplicate or malformed package field {key}"))
        }

        fields = fields.set(key, value)
      }
    }

    guard fields.keys() == ["A", "C", "P", "V"] else { return Err(invalid("package identity field missing")) }
    let name = fields.get("P")?
    let version = fields.get("V")?
    let arch = fields.get("A")?
    let checksum = fields.get("C")?
    return Err(invalid(f"duplicate package {name}")) when name in rows.keys()
    rows = rows.set(name, f"{name}\t{version}\t{arch}\t{checksum}")
  }

  guard rows.len() == 70 else { return Err(invalid(f"expected 70 unique APK records, got {rows.len()}")) }
  Ok(rows.values().join(separator: "\n") + "\n")
}

proc inventory_digest(database: Path) -> Result[Str, Error] {
  Ok(hash.sha256(bytes.from_text(package_inventory(database.read_text()?)?)).hex())
}

proc require_digest(path: Path, expected: Str) {
  guard (path.kind(follow_symlinks: false)? ?? "") == "file" else {
    return Err(invalid(f"missing regular donor file: {path}"))
  }
  let actual = hash.digest_file(path, "sha256")?.hex()
  guard actual == expected else { return Err(invalid(f"donor digest mismatch: {path}")) }
  Ok(())
}

proc admit() {
  let host = system.uname()?
  guard host.sysname == "Linux" and host.machine in ["x86_64", "aarch64"] else {
    return Err(invalid("unsupported qualification image architecture"))
  }
  let lock = process.script_path()?.parent() / "qualification.image-identity.lock"
  let matches = [line.split(" ") for line in lock.read_text()?.split("\n") if line.starts_with(host.machine + " ")]
  guard matches.len() == 1 and matches[0].len() == 7 else {
    return Err(invalid(f"invalid identity lock for {host.machine}"))
  }
  let row = matches[0]
  guard row[1] == "70" else { return Err(invalid("invalid package count lock")) }
  guard inventory_digest(p"/lib/apk/db/installed")? == row[2] else {
    return Err(invalid(f"installed APK closure mismatch for {host.machine}"))
  }
  require_digest(p"/opt/laputa/cpython/bin/python3.15", row[3])
  require_digest(p"/opt/laputa/cpython/lib/libpython3.15.so.1.0", row[4])
  require_digest(p"/opt/laputa/cpython/lib/python3.15/platform.py", row[5])
  require_digest(fp"/lib/ld-musl-{host.machine}.so.1", row[6])
  Ok(())
}

proc check(arguments: List[Str]) {
  if arguments.len() == 2 and arguments[0] == "inventory" {
    print (inventory_digest(fp"{arguments[1]}")?)
    return Ok(())
  }

  guard arguments.is_empty() else {
    return Err(invalid("usage: qualification_identity.xsh [inventory APK-DATABASE]"))
  }
  admit()
  print "qualification-image-identity: verified APK closure and native libc/cpython donor files"
  Ok(())
}

match check(args) {
  Ok(_) => exit 0
  Err(failure) => {
    eprint $failure.message
    exit 1
  }
}
