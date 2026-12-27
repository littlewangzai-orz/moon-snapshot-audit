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
fn is_receiver(expr : @syntax.Expr, ctx : String) -> Bool {
  unwrapped(expr) is Ident(id={ name: Ident(name~), .. }, ..) && name == ctx
}

///|
/// Restrict type-qualified forms to the official package. A bare Test could
/// refer to a different type unless we also resolve imports.
fn is_test_snapshot(func : @syntax.Expr) -> Bool {
  unwrapped(func)
  is Method(
    type_name={ name: Dot(pkg="test", id="Test"), is_object: false, .. },
    method_name={ name: "snapshot", .. },
    ..
  )
}

///|
/// A successful pattern may rebind the name in the following expression.
/// Visit the condition itself before applying its bindings.
fn AuditVisitor::after_condition(
  self : AuditVisitor,
  condition : @syntax.Expr?,
) -> AuditVisitor {
  if condition is Some(c) {
    self.visit_Expr(c)
    if condition_binds(c, self.context) {
      return { ..self, uncertain: true, }
    }
  }
  self
}

///|
/// The iterable and all initializer RHSs see the enclosing scope. State
/// variables remain in scope for nobreak, but iteration patterns do not.
fn AuditVisitor::visit_loop(
  self : AuditVisitor,
  initial : @list.List[(@syntax.Binder, @syntax.Expr)],
  step : @list.List[(@syntax.Binder, @syntax.Expr)],
  body : @syntax.Expr,
  pattern_binds~ : Bool = false,
  condition~ : @syntax.Expr? = None,
  filter~ : @syntax.Expr? = None,
  nobreak_~ : @syntax.Expr? = None,
  where_clause~ : @syntax.WhereClause? = None,
) -> Unit {
  initial.each(pair => self.visit_Expr(pair.1))
  if initial.any(pair => pair.0.name == self.context) {
    return
  }
  if nobreak_ is Some(e) {
    self.visit_Expr(e)
  }
  if pattern_binds {
    return
  }
  let iteration = self.after_condition(condition)
  step.each(pair => iteration.visit_Expr(pair.1))
  if where_clause is Some(w) {
    @syntax.IterVisitor::visit_WhereClause(iteration.base(), w)
  }
  iteration.after_condition(filter).visit_Expr(body)
}

///|
/// Never turn a possibly rebound name into a definite reference. Delegate
/// ordinary traversal to the parser, keeping any uncertainty in this subtree.
impl @syntax.IterVisitor for AuditVisitor with fn visit_Expr(self, expr) {
  let ctx = self.context
  let ambiguous = match expr {
    DotApply(self=receiver, method_name~, args~, loc~, ..) => {
      if method_name.name == "snapshot" && is_receiver(receiver, ctx) {
        self.record(args, position(loc))
      }
      false
    }
    Apply(func~, args~, loc~) if is_test_snapshot(func) => {
      // Labelled arguments can come before the receiver.
      if args.filter(a => a.kind is Positional).to_array() is [arg] &&
        is_receiver(arg.value, ctx) {
        self.record(args, position(loc))
      }
      false
    }
    Pipe(lhs=receiver, rhs=call, loc~)
    | RevPipe(lhs=call, rhs=receiver, loc~) if is_receiver(receiver, ctx) => {
      // No explicit receiver here, so visiting the Apply cannot double-count it.
      if unwrapped(call) is Apply(func~, args~, ..) &&
        is_test_snapshot(func) &&
        !args.any(a => a.kind is Positional) {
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
    ForEach(
      patterns~,
      expr=source,
      init~,
      continue_block~,
      body~,
      else_block~,
      where_clause~,
      ..
    ) => {
      self.visit_Expr(source)
      self.visit_loop(
        init,
        continue_block,
        body,
        pattern_binds=patterns.any(p => binds(p, ctx)),
        nobreak_=else_block,
        where_clause~,
      )
      return
    }
    For(
      binders~,
      condition~,
      continue_block~,
      body~,
      for_else~,
      where_clause~,
      ..
    ) => {
      self.visit_loop(
        binders,
        continue_block,
        body,
        condition~,
        nobreak_=for_else,
        where_clause~,
      )
      return
    }
    ListComprehension(kind~, guard_~, body~, ..) => {
      match kind {
        Foreach(patterns~, expr=source, init~, continue_block~) => {
          self.visit_Expr(source)
          self.visit_loop(
            init,
            continue_block,
            body,
            pattern_binds=patterns.any(p => binds(p, ctx)),
            filter=guard_,
          )
        }
        For(binders~, condition~, continue_block~, ..) =>
          self.visit_loop(
            binders,
            continue_block,
            body,
            condition~,
            filter=guard_,
          )
      }
      return
    }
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
