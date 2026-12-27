///|
// A trailing slash makes even lstat follow a directory link on Linux.
// Check prefixes before asking about the full, unmodified argument.
fn input_kind(path : String) -> @fs.FileKind raise {
  for i in 1..<path.length() {
    if path[i] == '/' &&
      path[i - 1] != '/' &&
      @fs.kind(path[:i], follow_symlink=false) is SymLink {
      return SymLink
    }
  }
  @fs.kind(path, follow_symlink=false)
}

///|
fn collect_files(root : String, errors : Array[String]) -> Array[String] {
  let files = []
  let pending = [""]
  while pending.pop() is Some(dir) {
    let names = @fs.read_dir(root + "/" + dir) catch {
      _ => {
        errors.push(if dir.is_empty() { "." } else { dir })
        continue
      }
    }
    // x/fs decodes invalid UTF-8 with U+FFFD. Never open an ambiguous
    // spelling twice or conflate two Linux directory entries.
    let seen : Map[String, Unit] = Map([])
    for name in names {
      if seen.contains(name) {
        errors.push(if dir.is_empty() { name } else { dir + "/" + name })
        continue
      }
      seen[name] = ()
      match name {
        ".git"
        | ".mooncakes"
        | "_build"
        | "target"
        | "node_modules"
        | "__snapshot__" => continue
        _ => ()
      }
      let path = if dir.is_empty() { name } else { dir + "/" + name }
      let kind = @fs.kind(root + "/" + path, follow_symlink=false) catch {
        _ => {
          errors.push(path)
          continue
        }
      }
      match kind {
        Directory => pending.push(path)
        Regular if path.has_suffix(".mbt") => files.push(path)
        _ => ()
      }
    }
  }
  files.sort_by(String::lexical_compare)
  files
}

///|
fn scan(input : String) -> @lib.Report {
  let errors : Array[String] = []
  let sources : Array[@lib.Source] = []
  let stripped = input.trim_end(chars="/")
  let name = stripped.rev_after("/").unwrap_or(stripped).to_owned()
  let kind = input_kind(input) catch { _ => @fs.FileKind::Unknown }
  let files = match kind {
    Directory => collect_files(input, errors)
    Regular if name.has_suffix(".mbt") => [name]
    _ => {
      let label = if name.is_empty() || name == ".." { "." } else { name }
      return @lib.audit([], read_errors=[label])
    }
  }
  for path in files {
    let full = if kind is Directory { input + "/" + path } else { input }
    let text = @utf8.decode(@fs.read_file(full)) catch {
      _ => {
        errors.push(path)
        continue
      }
    }
    sources.push({ path, text, })
  }
  errors.sort_by(String::lexical_compare)
  @lib.audit(sources, read_errors=errors)
}
