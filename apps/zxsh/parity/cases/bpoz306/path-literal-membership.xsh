let seen: List[Path] = [p"/etc/hosts", p"/etc/passwd"]
print f"{"/etc/hosts" in seen}"
print f"{"/etc/nope" in seen}"
print f"{"/etc/nope" not in seen}"
let rel = p"/etc/hosts".strip_prefix("/etc")?
let kind = match rel {
  "hosts" | "resolv.conf" => "network",
  else => "other",
}
print $kind
let full = p"/etc/passwd"
let which = match full {
  "/etc/hosts" | "/etc/passwd" => "known",
  else => "unknown",
}
print $which
