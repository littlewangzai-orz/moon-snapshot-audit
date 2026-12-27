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
  visit_LexScanCasePattern,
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
fn has_binder(expr : @syntax.Expr, context : String) -> Bool {
  let probe = Bindings::{ context, found: false, }
  probe.visit_Expr(expr)
  probe.found
}

///|
fn condition_binds(expr : @syntax.Expr, context : String) -> Bool {
  match unwrapped(expr) {
    Is(pat~, ..) => binds(pat, context)
    RegexMatch(bindings~, ..) =>
      has_binder(expr, context) ||
      bindings.any(b => b.1 is None && b.0.name == context)
    Infix(lhs~, rhs~, ..) =>
      condition_binds(lhs, context) || condition_binds(rhs, context)
    _ => false
  }
}

///|
impl @syntax.IterVisitor for AuditVisitor with fn visit_LexScanCase(
  self,
  branch,
) {
  let probe = Bindings::{ context: self.context, found: false, }
  probe.visit_LexScanCasePattern(branch.pat)
  let ambiguous = probe.found ||
    branch.bindings.any(b => {
      b.1.map_or(b.0.name == self.context, v => v.name == self.context)
    })
  let visitor = if ambiguous { { ..self, uncertain: true, } } else { self }
  visitor.visit_Expr(branch.body)
}

///|
impl @syntax.IterVisitor for AuditVisitor with fn visit_Case(self, branch) {
  if !binds(branch.pattern, self.context) {
    let visitor = if branch.guard_.map_or(false, g => {
        condition_binds(g, self.context)
      }) {
      { ..self, uncertain: true, }
    } else {
      self
    }
    @syntax.IterVisitor::visit_Case(visitor.base(), branch)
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
    DotApply(self=receiver, method_name~, args~, loc~, ..) => {
      if method_name.name == "snapshot" &&
        unwrapped(receiver) is Ident(id={ name: Ident(name~), .. }, ..) &&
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
    ListComprehension(..) => has_binder(expr, ctx)
    Infix(lhs~, rhs~, ..) if condition_binds(lhs, ctx) => {
      self.visit_Expr(lhs)
      let branch = { ..self, uncertain: true, }
      branch.visit_Expr(rhs)
      return
    }
    If(cond~, ifso~, ifnot~, ..)
    | Guard(cond~, body=ifso, otherwise=ifnot, ..)
    | While(loop_cond=cond, loop_body=ifso, while_else=ifnot, ..) if condition_binds(
        cond, ctx,
      ) => {
      // Successful patterns bind only in the successful branch.
      self.visit_Expr(cond)
      let branch = { ..self, uncertain: true, }
      branch.visit_Expr(ifso)
      if ifnot is Some(other) {
        self.visit_Expr(other)
      }
      return
    }
    Quantifier(binder~, ..) => binder.name == ctx
    _ => false
  }
  let visitor = if ambiguous { { ..self, uncertain: true, } } else { self }
  @syntax.IterVisitor::visit_Expr(visitor.base(), expr)
}
