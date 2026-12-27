///|
fn scan(text : String) -> Report {
  audit([{ path: "demo.mbt", text, }])
}

///|
test "the same test owns both calls including a conditional reference" {
  let r = scan(
    (
      #|test "same" (ctx : @test.Test) {
      #|  if true { ctx.snapshot(filename="x//./file") }
      #|  ctx.snapshot(
      #|    // relative to this test package
      #|    filename = "./x/file",
      #|  )
      #|}
      #|test "same" { ignore(42) }
    ),
  )
  assert_eq(r.exit_code(), 0)
  assert_eq(r.summary.targets, 1)
  let t = r.targets[0]
  assert_eq(t.path, "__snapshot__/x/file")
  assert_eq(t.owners.length(), 1)
  assert_eq(t.owners[0].calls.map(p => p.line), [2, 3])
}

///|
test "identical contents and names still give one conflict with three owners" {
  let a : Source = {
    path: "a.mbt",
    text: (
      #|test "copy" (t : @test.Test) { t.writeln("x"); t.snapshot(filename="a\u002eb") }
      #|test "copy" (t : @test.Test) { t.writeln("x"); t.snapshot(filename="a.b") }
    ),
  }
  let b : Source = {
    path: "b.mbt",
    text: (
      #|test "copy" (t : @test.Test) { t.writeln("x"); t.snapshot(filename="./a\u{2e}b") }
    ),
  }
  let r = audit([b, a])
  assert_eq(r.exit_code(), 1)
  assert_eq(Json(r).stringify(), Json(audit([a, b])).stringify())
  assert_eq(r.diagnostics.length(), 1)
  let d = r.diagnostics[0]
  assert_eq(d.code, "SA001")
  assert_eq(d.target, Some("__snapshot__/a.b"))
  assert_eq(d.owners.map(o => o.file), ["a.mbt", "a.mbt", "b.mbt"])
  assert_eq(d.owners.map(o => o.declaration.line), [1, 2, 1])
  assert_true(d.message.contains("may"))
}

///|
test "anonymous context, CRLF, Unicode scalar columns" {
  let r = scan(
    "test (ctx : @test.Test) {\r\n  ignore(\"中🍀\"); ctx.snapshot(filename=\"图\")\r\n}",
  )
  assert_eq(r.targets[0].path, "__snapshot__/图")
  let owner = r.targets[0].owners[0]
  assert_true(owner.name is None)
  assert_eq(owner.calls[0].line, 2)
  assert_eq(owner.calls[0].column, 17)
}

///|
test "ordinary functions, text, comments and shadowed receivers do not own targets" {
  let r = scan(
    (
      #|fn helper(t : @test.Test) -> Unit { t.snapshot(filename="p") }
      #|test "text" (t : @test.Test) {
      #|  // t.snapshot(filename="p")
      #|  ignore("t.snapshot(filename=\"p\")")
      #|  other.snapshot(filename="p")
      #|  if ok { let t = other; t.snapshot(filename="p") }
      #|  let f = (t) => t.snapshot(filename="p")
      #|  match value { Some(t) => t.snapshot(filename="p"); None => () }
      #|  for t in objs { t.snapshot(filename="p") }
      #|  let (t, _) = pair
      #|  t.snapshot(filename="p")
      #|}
      #|test "no context" { t.snapshot(filename="p") }
    ),
  )
  assert_eq(r.summary.targets, 0)
  assert_eq(r.summary.errors, 0)
}

///|
test "scope ends at block boundary and let initializer sees outer context" {
  let r = scan(
    (
      #|test "scope" (t : @test.Test) {
      #|  if ok { let t = other; t.snapshot(filename="bad") }
      #|  t.snapshot(filename="good")
      #|  let t = t.snapshot(filename="good")
      #|  t.snapshot(filename="bad")
      #|}
    ),
  )
  assert_eq(r.summary.targets, 1)
  assert_eq(r.targets[0].path, "__snapshot__/good")
  assert_eq(r.targets[0].owners[0].calls.map(p => p.line), [3, 4])
}

///|
test "dynamic, interpolated, concatenated and punned names stay separate" {
  let r = scan(
    (
      #|test "dynamic" (x : @test.Test) {
      #|  x.snapshot(filename=name)
      #|  x.snapshot(filename="x" + name)
      #|  x.snapshot(filename="out-\{name}")
      #|  x.snapshot(filename~)
      #|}
    ),
  )
  assert_eq(r.exit_code(), 0)
  assert_eq(r.summary.targets, 0)
  assert_eq(r.summary.hints, 4)
  assert_eq(r.diagnostics.map(d => d.line), [2, 3, 4, 5])
  assert_true(
    r.diagnostics.all(d => {
      d.code == "SA002" && d.target is None && d.test_name == Some("dynamic")
    }),
  )
}

///|
test "unsafe paths, decoded controls, Linux case and backslash semantics" {
  let r = scan(
    (
      #|test "paths" (x : @test.Test) {
      #|  x.snapshot(filename="")
      #|  x.snapshot(filename="./")
      #|  x.snapshot(filename="../x")
      #|  x.snapshot(filename="x/../y")
      #|  x.snapshot(filename="/tmp/x")
      #|  x.snapshot(filename="line\nfeed")
      #|  x.snapshot(filename="a\u{7f}")
      #|  x.snapshot(filename="\u002froot")
      #|  x.snapshot(filename="A")
      #|  x.snapshot(filename="a")
      #|  x.snapshot(filename="a\\b")
      #|}
    ),
  )
  assert_eq(r.exit_code(), 0)
  assert_eq(r.summary.hints, 8)
  assert_true(r.diagnostics.all(d => d.code == "SA003" && d.target is None))
  assert_eq(r.targets.map(t => t.path), [
    "__snapshot__/A", "__snapshot__/a", "__snapshot__/a\\b",
  ])
}

///|
test "pure grouping normalizes source spellings and never changes the input" {
  let a : Reference = {
    file: "./pkg//a.mbt",
    name: None,
    declaration: { line: 1, column: 1, },
    call: { line: 3, column: 3, },
    filename: "p",
  }
  let b = { ..a, file: "pkg/a.mbt", call: { line: 2, column: 3, }, }
  let c = { ..a, file: "pkg/b.mbt", filename: "./p", }
  let refs = [c, a, b]
  let r = group(refs)
  assert_eq(refs[0].file, c.file)
  assert_eq(r.summary.files, 2)
  assert_eq(r.summary.conflicts, 1)
  assert_eq(r.targets[0].owners[0].calls.map(p => p.line), [2, 3])
  assert_eq(Json(r).stringify(), Json(group([b, c, a])).stringify())
  assert_eq(group([{ ..a, file: "/abs/test.mbt", }]).exit_code(), 2)
}
