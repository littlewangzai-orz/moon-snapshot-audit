///|
fn main {
  let text =
    #|test "one" (t : @test.Test) { t.snapshot(filename="log.txt") }
  let report = @audit.audit([{ path: "lib/check.mbt", text, }])
  let owner = report.targets[0].owners[0]
  let reference : @audit.Reference = {
    file: owner.file,
    name: owner.name,
    declaration: owner.declaration,
    call: owner.calls[0],
    filename: "log.txt",
  }
  let grouped = @audit.group([
    reference,
    { ..reference, file: "lib/other.mbt", },
  ])
  println(
    "\{report.exit_code()} -> \{grouped.exit_code()}: \{grouped.targets[0].path} (\{grouped.targets[0].owners.length()} owners)",
  )
}
