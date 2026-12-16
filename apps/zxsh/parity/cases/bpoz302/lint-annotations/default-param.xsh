##! Default parameter annotation fixture.
const defaults = {jobs: 4}
pure next() -> Int { 3 }
pure choose(jobs: Int = defaults.jobs + 1, value: Int = next()) -> Int {
  jobs + value
}
let result = choose(value: 7)
print $result
