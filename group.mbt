///|
/// Normalize lexically, without resolving any path on disk.
fn relative(raw : String, snapshot~ : Bool = false) -> Result[String, String] {
  if raw.has_prefix("/") {
    return Err("absolute path")
  }
  if raw.iter().any(c => c.is_control()) {
    return Err("control character")
  }
  // A terminal directory marker is not equivalent to the file it follows.
  if snapshot && (raw.has_suffix("/") || raw.has_suffix("/.")) {
    return Err("expected a file, got a directory path")
  }
  let parts = []
  for part in raw.split("/") {
    match part {
      "" | "." => continue
      ".." => return Err("parent directory segment")
      _ => parts.push(part.to_owned())
    }
  }
  if parts.is_empty() {
    return Err("empty path")
  }
  Ok(parts.join("/"))
}

///|
fn problem(file : String, pos : Position, message : String) -> Diagnostic {
  {
    code: "SA004",
    message,
    suggestion: "Check the source path, permissions, UTF-8 encoding and syntax.",
    file,
    line: pos.line,
    column: pos.column,
    test_name: None,
    target: None,
    owners: [],
  }
}

///|
fn hint(
  code : String,
  file : String,
  name : String?,
  pos : Position,
  reason : String,
) -> Diagnostic {
  {
    code,
    file,
    line: pos.line,
    column: pos.column,
    test_name: name,
    message: reason,
    suggestion: "Use a nonempty relative file literal. Avoid parent segments, control characters and directory endings.",
    target: None,
    owners: [],
  }
}

///|
fn shared(target : Target) -> Diagnostic {
  let owner = target.owners[0]
  let call = owner.calls[0]
  {
    code: "SA001",
    file: owner.file,
    line: call.line,
    column: call.column,
    test_name: owner.name,
    target: Some(target.path),
    owners: target.owners,
    message: "Multiple tests share this target and may overwrite each other.",
    suggestion: "Give each test a distinct snapshot filename.",
  }
}

///|
/// Group pre-extracted references without parsing or mutating the caller's array.
/// The file count includes distinct source paths represented by the references.
pub fn group(references : Array[Reference]) -> Report {
  let files : Map[String, Unit] = Map([])
  let valid = []
  let issues = []
  for r in references {
    match relative(r.file) {
      Err(reason) =>
        issues.push(problem(".", r.call, "Invalid source path: " + reason))
      Ok(file) => {
        files[file] = ()
        valid.push({ ..r, file, })
      }
    }
  }
  finish(valid, issues, files.length())
}

///|
/// Only fresh arrays owned by the current scan reach this function.
fn finish(
  refs : Array[Reference],
  issues : Array[Diagnostic],
  files : Int32,
) -> Report {
  let groups : Map[String, Map[(String, Position), Owner]] = Map([])
  refs.sort_by_key(r => (r.file, r.declaration, r.name, r.call))
  for r in refs {
    let filename = match relative(r.filename, snapshot=true) {
      Ok(value) => value
      Err(reason) => {
        issues.push(
          hint(
            "SA003",
            r.file,
            r.name,
            r.call,
            "Unsupported snapshot path: " + reason,
          ),
        )
        continue
      }
    }
    let dir = r.file.rev_before("/").map_or("", p => p.to_owned() + "/")
    let path = dir + "__snapshot__/" + filename
    let owners = groups.get_or_init(path, () => Map([]))
    let owner = owners.get_or_init((r.file, r.declaration), () => {
      file: r.file,
      declaration: r.declaration,
      name: r.name,
      calls: [],
    })
    owner.calls.push(r.call)
  }
  let targets : Array[Target] = []
  for path, by_test in groups {
    let owners = by_test.values().to_array()
    owners.sort_by((a, b) => {
      match a.file.lexical_compare(b.file) {
        0 => Compare::compare(a.declaration, b.declaration)
        order => order
      }
    })
    for owner in owners {
      owner.calls.sort()
    }
    let target = Target::{ path, owners, }
    targets.push(target)
    if owners.length() > 1 {
      issues.push(shared(target))
    }
  }
  targets.sort_by((a, b) => a.path.lexical_compare(b.path))
  issues.sort_by((a, b) => {
    match a.file.lexical_compare(b.file) {
      0 =>
        (a.line, a.column, a.code, a.target, a.message, a.test_name).compare(
          (b.line, b.column, b.code, b.target, b.message, b.test_name),
        )
      order => order
    }
  })
  let errors = issues.count_if(d => d.code == "SA004")
  let conflicts = issues.count_if(d => d.code == "SA001")
  let hints = issues.length() - conflicts - errors
  {
    schema_version: 1,
    targets,
    diagnostics: issues,
    summary: { files, targets: targets.length(), conflicts, hints, errors, },
    notice: if files == 0 && errors == 0 {
      Some("No .mbt source files found.")
    } else {
      None
    },
  }
}
