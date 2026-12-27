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

///|
test "guard binders in match arms cannot create shared owners" {
  let r = scan(
    (
      #|test "shadow" (t : @test.Test) {
      #|  match 1 {
      #|    _ if Some(1) is Some(t) => t.snapshot(filename="x")
      #|    _ => ()
      #|  }
      #|}
      #|test "real" (t : @test.Test) { t.snapshot(filename="x") }
    ),
  )
  assert_eq(r.exit_code(), 0)
  assert_eq(r.targets[0].owners.length(), 1)
  assert_eq(r.targets[0].owners[0].name, Some("real"))
  assert_eq(r.diagnostics[0].code, "SA002")
  assert_eq(r.diagnostics[0].line, 3)
}

///|
test "parenthesized direct calls and literal type constraints" {
  let r = scan(
    (
      #|test "direct" (t : @test.Test) {
      #|  (t).snapshot(filename=("x"))
      #|  (t : @test.Test).snapshot(filename=("x" : String))
      #|  (other).snapshot(filename="x")
      #|}
    ),
  )
  assert_eq(r.summary.targets, 1)
  assert_eq(r.targets[0].owners[0].calls.map(p => p.line), [2, 3])
  assert_eq(r.summary.hints, 0)
}

///|
test "legacy surrogate pair, octal and hex escapes agree with MoonBit" {
  let r = scan(
    (
      #|test "a\"b" (t : @test.Test) { t.snapshot(filename="\uD83D\uDE80\x2e\o141") }
      #|test "b" (t : @test.Test) { t.snapshot(filename="🚀.a") }
    ),
  )
  assert_eq(r.exit_code(), 1)
  assert_eq(r.targets[0].path, "__snapshot__/🚀.a")
  assert_eq(r.targets[0].owners[0].name, Some("a\"b"))
}

///|
test "invalid Unicode scalar discards even valid earlier calls in that file" {
  for
    value in [
      "\\uD800", "\\uDC00", "\\uD800\\u{DC00}", "\\u{110000}", "\\u{}", "\\q",
    ] {
    let r = scan(
      "test (t : @test.Test) { t.snapshot(filename=\"x\"); t.snapshot(filename=\"\{value}\") }",
    )
    assert_eq(r.exit_code(), 2)
    assert_eq(r.summary.targets, 0)
    assert_eq(r.diagnostics[0].code, "SA004")
  }
}

///|
test "short circuit and regex bindings cannot create false owners" {
  let r = scan(
    (
      #|test "bindings" (t : @test.Test) {
      #|  ignore(Some(1) is Some(t) && { t.snapshot(filename="x"); true })
      #|  lexmatch "ab" {
      #|    (re"a" + (re".+" as t), after=_) => t.snapshot(filename="x")
      #|    _ => ()
      #|  }
      #|  guard [1].all(t => t == 1) else { return }
      #|  t.snapshot(filename="good")
      #|}
    ),
  )
  assert_eq(r.summary.errors, 0)
  assert_eq(r.targets.map(t => t.path), ["__snapshot__/good"])
  assert_eq(r.targets[0].owners[0].calls[0].line, 8)
}

///|
test "conflicting named arguments and invalid test names" {
  let r = scan(
    (
      #|test (t : @test.Test) { t.snapshot(filename="x", filename~) }
    ),
  )
  assert_eq(r.summary.hints, 1)
  assert_eq(r.summary.targets, 0)
  let invalid = scan(
    (
      #|test "bad\q" (t : @test.Test) { t.snapshot(filename="x") }
    ),
  )
  assert_eq(invalid.exit_code(), 2)
  assert_eq(invalid.summary.targets, 0)
}

///|
test "a successful pattern does not shadow the parameter in else" {
  let report = scan(
    (
      #|test "arms" (t : @test.Test) {
      #|  if Some(1) is Some(t) {
      #|    t.snapshot(filename="bad")
      #|  } else {
      #|    t.snapshot(filename="good")
      #|  }
      #|}
    ),
  )
  assert_eq(report.targets.map(t => t.path), ["__snapshot__/good"])
  assert_eq(report.targets[0].owners[0].calls[0].line, 5)
  assert_eq(report.summary.hints, 1)
}

///|
test "a read failure does not mask other files, hints or conflicts" {
  let text =
    #|test "same" (t : @test.Test) {
    #|  t.snapshot(filename="shared")
    #|  t.snapshot(filename=n)
    #|  t.snapshot(filename="/outside")
    #|}
  let a = Source::{ path: "file.mbt", text, }
  let b = Source::{ path: "b.mbt", text, }
  let r = audit([a, b], read_errors=["d", "a"])
  assert_eq(r.exit_code(), 2)
  assert_eq(r.summary.conflicts, 1)
  assert_eq(r.summary.errors, 2)
  assert_eq(r.summary.hints, 4)
  assert_eq(
    Json(r).stringify(),
    Json(audit([b, a], read_errors=["a", "d"])).stringify(),
  )
}
