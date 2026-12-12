let child = spawn run true ?
let done: Result[List[Status], ProcessError] = wait [child]
let statuses = done?
print ${statuses.len()}
