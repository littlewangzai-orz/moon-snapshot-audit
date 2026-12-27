///|
/// A UTF-8 source supplied in memory. Paths are relative to one project root.
pub(all) struct Source {
  path : String
  text : String
}

///|
/// One-based line and Unicode scalar column, counting a tab as one character.
#derive(Eq, Compare, Hash, ToJson)
pub(all) struct Position {
  line : Int32
  column : Int32
}

///|
/// One direct call. The filename is the decoded value, without __snapshot__/.
pub(all) struct Reference {
  file : String
  name : String?
  declaration : Position
  call : Position
  filename : String
}

///|
/// One test, identified by file and declaration, with every use of this target.
pub struct Owner {
  file : String
  name : String?
  declaration : Position
  calls : Array[Position]
}

///|
/// Preserve an explicit null for anonymous tests, even on older JSON readers.
pub impl ToJson for Owner with fn to_json(self) {
  {
    "file": Json(self.file),
    "name": match self.name {
      Some(name) => Json(name)
      None => @json.null
    },
    "declaration": Json(self.declaration),
    "calls": Json(self.calls),
  }
}

///|
/// A normalized, project-relative snapshot path and its ordered owners.
#derive(ToJson)
pub struct Target {
  path : String
  owners : Array[Owner]
}

///|
/// An issue anchored at a call or error. SA001 includes every owner and call.
#derive(ToJson)
pub struct Diagnostic {
  code : String
  message : String
  suggestion : String
  file : String
  line : Int32
  column : Int32
  test_name : String?
  target : String?
  owners : Array[Owner]
}

///|
/// Files supplied, distinct targets, shared groups, nonfatal hints and errors.
#derive(ToJson)
pub struct Summary {
  files : Int32
  targets : Int32
  conflicts : Int32
  hints : Int32
  errors : Int32
}

///|
/// Stable schema v1 report. An empty scan includes a human-readable notice.
#derive(ToJson)
pub struct Report {
  schema_version : Int32
  summary : Summary
  targets : Array[Target]
  diagnostics : Array[Diagnostic]
  notice : String?
}

///|
/// Incomplete analysis takes precedence over shared targets. Hints are nonfatal.
pub fn Report::exit_code(self : Report) -> Int32 {
  if self.summary.errors > 0 {
    2
  } else if self.summary.conflicts > 0 {
    1
  } else {
    0
  }
}
