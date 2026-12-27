///|
/// Audit in-memory sources. No filesystem access or test execution occurs.
/// Supply project-relative read failures to include them in the same report.
pub fn audit(
  sources : Array[Source],
  read_errors~ : Array[String] = [],
) -> Report {
  let refs = []
  let issues = []
  let start = Position::{ line: 1, column: 1, }
  for path in read_errors {
    let file = match relative(path) {
      Ok(file) => file
      Err(_) => "."
    }
    issues.push(
      problem(file, start, "Cannot read a regular .mbt file or directory."),
    )
  }
  for source in sources {
    let file = match relative(source.path) {
      Err(reason) => {
        issues.push(problem(".", start, "Invalid source path: " + reason))
        continue
      }
      Ok(file) => file
    }
    let (items, reports) = @parser.parse_string(source.text, name=file)
    if !reports.is_empty() {
      for report in reports {
        issues.push(problem(file, position(report.loc), report.msg))
      }
      continue
    }
    // Keep a file's results private until even its literal escapes are checked.
    let local_refs = []
    let local_issues = []
    for item in items {
      guard item is TopTest(expr~, name~, params=Some(params), loc~, ..) else {
        continue
      }
      guard params.head() is Some(Positional(binder~, ty~)) else { continue }
      guard is_context(ty) else { continue }
      let test_name = match name {
        None => None
        Some((raw, name_loc)) => {
          guard decode(raw) is Some(decoded) else {
            local_issues.push(
              problem(
                file,
                position(name_loc),
                "Invalid string escape in test name.",
              ),
            )
            continue
          }
          Some(decoded)
        }
      }
      let visitor : AuditVisitor = {
        file,
        name: test_name,
        declaration: position(loc),
        context: binder.name,
        refs: local_refs,
        issues: local_issues,
        uncertain: false,
      }
      visitor.visit_Expr(expr)
    }
    if local_issues.any(d => d.code == "SA004") {
      issues.append(local_issues.filter(d => d.code == "SA004"))
    } else {
      refs.append(local_refs)
      issues.append(local_issues)
    }
  }
  finish(refs, issues, sources.length())
}

///|
fn position(loc : @basic.Location) -> Position {
  { line: loc.start.lnum.max(1), column: loc.start.column().max(1), }
}

///|
fn is_context(ty : @syntax.Type?) -> Bool {
  match ty {
    Some(Name(constr_id~, ..)) =>
      match constr_id.id {
        Dot(pkg="test", id="Test") | Ident(name="Test") => true
        _ => false
      }
    None => true
    _ => false
  }
}

///|
priv struct AuditVisitor {
  file : String
  name : String?
  declaration : Position
  context : String
  refs : Array[Reference]
  issues : Array[Diagnostic]
  uncertain : Bool
}

///|
extend AuditVisitor with @syntax.IterVisitor::{base, visit_Expr}

///|
fn unwrapped(expr : @syntax.Expr) -> @syntax.Expr {
  match expr {
    Group(expr~, group=Paren, ..) | Constraint(expr~, ..) => unwrapped(expr)
    _ => expr
  }
}

///|
fn literal(expr : @syntax.Expr) -> String? {
  match unwrapped(expr) {
    Constant(c=String(raw), ..) => Some(raw)
    _ => None
  }
}

///|
fn AuditVisitor::record(
  self : AuditVisitor,
  args : @list.List[@syntax.Argument],
  call : Position,
) -> Unit {
  let filenames = args.filter(arg => {
    match arg.kind {
      Labelled(label)
      | LabelledPun(label)
      | LabelledOption(label~, ..)
      | LabelledOptionPun(label~, ..) => label.name == "filename"
      Positional => false
    }
  })
  let raw = match filenames.to_array() {
    [{ kind: Labelled(_), value, }] => literal(value)
    _ => None
  }
  if self.uncertain {
    let issue = hint(
      "SA002",
      self.file,
      self.name,
      call,
      "The test parameter may be shadowed here.",
    )
    self.issues.push({
      ..issue,
      suggestion: "Check the receiver or rename the inner binding.",
    })
    return
  }
  guard raw is Some(spelling) else {
    self.issues.push(
      hint(
        "SA002",
        self.file,
        self.name,
        call,
        "Cannot determine a single literal snapshot filename.",
      ),
    )
    return
  }
  guard decode(spelling) is Some(filename) else {
    self.issues.push(
      problem(self.file, call, "Invalid string escape in snapshot filename."),
    )
    return
  }
  self.refs.push({
    file: self.file,
    name: self.name,
    declaration: self.declaration,
    call,
    filename,
  })
}
