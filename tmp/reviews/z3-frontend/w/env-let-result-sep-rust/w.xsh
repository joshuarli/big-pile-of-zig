let r: Result[Unit] = env ({PATH: [p"/b:c"]}) {
}
match r { Ok(_) => print "ok"; Err(error) => print $error.message }
