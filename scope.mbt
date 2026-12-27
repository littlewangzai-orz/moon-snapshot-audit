///|
/// Probe only a binding pattern or a condition. The parser visits nested
/// binders in tuple, record, alias and constructor patterns for us.
priv struct Bindings {
  context : String
  mut found : Bool
}

///|
extend Bindings with @syntax.IterVisitor::{
  visit_Pattern,
  visit_Expr,
  visit_Parameter,
}

///|
impl @syntax.IterVisitor for Bindings with fn visit_Binder(self, binder) {
  if binder.name == self.context {
    self.found = true
  }
}

///|
fn binds(pattern : @syntax.Pattern, context : String) -> Bool {
  let probe = Bindings::{ context, found: false, }
  probe.visit_Pattern(pattern)
  probe.found
}

///|
fn condition_binds(expr : @syntax.Expr, context : String) -> Bool {
  let probe = Bindings::{ context, found: false, }
  probe.visit_Expr(expr)
  probe.found
}

///|
impl @syntax.IterVisitor for AuditVisitor with fn visit_Case(self, branch) {
  if !binds(branch.pattern, self.context) {
    @syntax.IterVisitor::visit_Case(self.base(), branch)
  }
}

///|
impl @syntax.IterVisitor for AuditVisitor with fn visit_Func(self, func) {
  let probe = Bindings::{ context: self.context, found: false, }
  for p in func.parameters {
    probe.visit_Parameter(p)
  }
  if !probe.found {
    @syntax.IterVisitor::visit_Func(self.base(), func)
  }
}

///|
/// Never turn a possibly rebound name into a definite reference. Delegate
/// ordinary traversal to the parser, keeping any uncertainty in this subtree.
impl @syntax.IterVisitor for AuditVisitor with fn visit_Expr(self, expr) {
  let ctx = self.context
  let ambiguous = match expr {
    DotApply(self=Ident(id~, ..), method_name~, args~, loc~, ..) => {
      if method_name.name == "snapshot" &&
        id.name is Ident(name~) &&
        name == ctx {
        self.record(args, position(loc))
      }
      false
    }
    Let(pattern~, expr=init, body~, ..) => {
      self.visit_Expr(init)
      if !binds(pattern, ctx) {
        self.visit_Expr(body)
      }
      return
    }
    LetMut(binder~, expr=init, body~, ..) => {
      self.visit_Expr(init)
      if binder.name != ctx {
        self.visit_Expr(body)
      }
      return
    }
    LetFn(name~, ..) if name.name == ctx => return
    LetAnd(bindings~, ..) if bindings.any(b => b.0.name == ctx) => return
    ForEach(patterns~, init~, ..) =>
      patterns.any(p => binds(p, ctx)) || init.any(b => b.0.name == ctx)
    For(binders~, condition~, ..) =>
      binders.any(b => b.0.name == ctx) ||
      condition.map_or(false, c => condition_binds(c, ctx))
    ListComprehension(..) => condition_binds(expr, ctx)
    If(cond~, ..) | Guard(cond~, ..) | While(loop_cond=cond, ..) =>
      condition_binds(cond, ctx)
    LexScan(cases~, ..) =>
      cases.any(c => {
        c.bindings.any(b => b.1.map_or(b.0.name == ctx, v => v.name == ctx)) ||
        (c.pat is Binder(b) && b.name == ctx)
      })
    Quantifier(binder~, ..) => binder.name == ctx
    _ => false
  }
  let visitor = if ambiguous { { ..self, uncertain: true, } } else { self }
  @syntax.IterVisitor::visit_Expr(visitor.base(), expr)
}
