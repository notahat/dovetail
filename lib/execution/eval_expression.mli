(** Evaluation of an {!Dovetail_core.Expression.t} against a row.

    Turns an expression into a closure the operators call once per row, as
    {!Eval_filter} does for a predicate and {!Eval_nested_loop_join} for a
    join's condition. Name lookups and operator dispatch happen once, when the
    closure is built; each call then does only array indices and structural
    comparisons, except that a subquery runs its plan, once per call or once per
    closure, as its plan says. A whole query that is an expression is evaluated
    once, outside any row.

    Out of scope: checking the expression. {!Dovetail_plan.Typecheck} is the
    home for kind discipline and attribute resolution, and callers are expected
    to have run it. The expression type and its printing stay in [core]; this
    module lives in [execution] because evaluating a subquery runs a plan. *)

open Dovetail_core
module Plan := Dovetail_plan

val build_predicate :
  eval_subquery:Sub_plan_evaluator.eval_subquery ->
  enclosing:Row.t list ->
  Row.kind ->
  Plan.Physical.expression ->
  Row.value ->
  bool
(** [build_predicate ~eval_subquery ~enclosing row_kind expression] returns a
    closure that evaluates [expression] against a single row of kind [row_kind]
    as a boolean predicate. [build_predicate] does no validation of its own: it
    walks [expression] once, looks each [Attribute_reference] up, and assembles
    operator closures. [And] and [Or] short-circuit, reading their right operand
    only when the left one doesn't decide the result.

    [enclosing] holds the rows around the one being evaluated, innermost first,
    as for a predicate inside a subquery; it is empty at the top level. Names
    resolve by {!Row.find_in_scope}, so a qualified name can reach an enclosing
    row. An attribute of an enclosing row is read once, when the closure is
    built, so the closure must be rebuilt when the enclosing rows change.

    An [Exists] runs its subquery through [eval_subquery], with the row pushed
    onto [enclosing], and is true when the subquery yields any row. Each run
    rebuilds the subquery's own closures, as the rule above requires. A subquery
    marked [Once_per_row] runs for each row. One marked [Once] runs for the
    first row that needs it, and its answer is given for every later row through
    the same closure. A subquery that no row needs, because there are no rows or
    [And] or [Or] skips it, doesn't run. An [Only] runs its subquery the same
    way, and is the single value of its single row. An [Exists] stops reading
    the subquery's rows once it has one.

    An [In] is true when a row's single value equals the [In]'s value, which is
    read from the row first. Marked [Once_per_row], its subquery runs for each
    row and stops at the first match. Marked [Once], it runs at most twice
    through the same closure, keeping the values it reads, as {!Subquery_values}
    describes, and doesn't run if no row needs it.

    Raises [Failure] when an [Only]'s subquery yields no rows or several, as in
    ["only: expected one row, got 3"].

    Pre: [expression] has been validated by {!Dovetail_plan.Typecheck} against
    [row_kind]. Every attribute resolves uniquely, every [Compare]'s operands
    agree on kind (and ordering operators only see ordered kinds), every [And] /
    [Or] / [Not] operand is [Bool], every [In]'s subquery has one attribute of
    its value's kind, every [Only]'s subquery has one attribute, and the whole
    expression is [Bool]. The closure fails with [assert false] if a violation
    reaches it. *)

val evaluate :
  eval_subquery:Sub_plan_evaluator.eval_subquery ->
  Plan.Physical.expression ->
  Scalar.value
(** [evaluate ~eval_subquery expression] is the value of [expression] outside
    any row, as for a whole query that is an expression, such as [1 = 1] or
    [only(r)]. It is any scalar, not only a [Bool]. Subqueries run through
    [eval_subquery] as for {!build_predicate}, inside a row with no attributes.

    Raises [Failure] as {!build_predicate}'s closure does.

    Pre: [expression] has been validated by {!Dovetail_plan.Typecheck} with no
    rows in scope, so it holds no [Attribute_reference], and otherwise as for
    {!build_predicate}, except that its kind may be any scalar kind. *)
