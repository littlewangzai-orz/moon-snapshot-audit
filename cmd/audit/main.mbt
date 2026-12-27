///|
fn print_owners(owners : Array[@lib.Owner]) -> Unit {
  for owner in owners {
    let file = owner.file.escape(quote=false)
    let name = match owner.name {
      Some(name) => name.escape()
      None => "<anonymous>"
    }
    let pos = owner.declaration
    for call in owner.calls {
      println(
        "\{file}:\{call.line}:\{call.column}  test \{name} (declared at \{pos.line}:\{pos.column})",
      )
    }
  }
}

///|
fn print_report(report : @lib.Report, list~ : Bool) -> Unit {
  if report.notice is Some(notice) {
    println(notice)
  }
  if list {
    for target in report.targets {
      println(target.path.escape(quote=false))
      print_owners(target.owners)
    }
  }
  for d in report.diagnostics {
    let location = match d.target {
      Some(target) => target.escape(quote=false)
      None => "\{d.file.escape(quote=false)}:\{d.line}:\{d.column}"
    }
    let context = match d.test_name {
      Some(name) if d.owners.is_empty() => "  test " + name.escape()
      _ => ""
    }
    println(
      "\{d.code}  \{location}\{context}  \{d.message.escape(quote=false)}",
    )
    if !list {
      print_owners(d.owners)
    }
    println("  \{d.suggestion.escape(quote=false)}")
  }
  let s = report.summary
  println(
    "Files \{s.files} | Targets \{s.targets} | Conflicts \{s.conflicts} | Hints \{s.hints} | Errors \{s.errors}",
  )
}

///|
fn main {
  let cmd = @argparse.Command(
    "moon-snapshot-audit",
    about="Read-only MoonBit file snapshot audit. Exit 0 for no conflicts, 1 for shared targets, 2 for incomplete scans or invalid arguments.",
    flags=[
      FlagArg("list", about="Show every known target and its owners."),
      FlagArg(
        "json",
        about="Write the full report as JSON, including all targets.",
      ),
    ],
    positionals=[
      PositionArg(
        "path",
        default_values=["."],
        about="Directory or single .mbt file. Symbolic links are skipped.",
      ),
    ],
  )
  let args = cmd.parse() catch {
    _ => {
      println("Invalid arguments. Use --help for usage.")
      @env.exit(2)
    }
  }
  let report = scan(args.values["path"][0])
  if args.flags.get("json") == Some(true) {
    println(Json(report).stringify())
  } else {
    print_report(report, list=args.flags.get("list") == Some(true))
  }
  @env.exit(report.exit_code())
}
