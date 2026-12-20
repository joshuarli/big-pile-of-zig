proc consume() -> Result[Unit] {
let rows = run.stream --text /bin/sh -c "echo row; exit 2"
for row in rows { print $row }
return Ok()
}
consume()?
