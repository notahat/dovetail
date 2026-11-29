(** Evaluation of an {!Dovetail_core.Expression.t} against a row.

    Turns an expression into a closure the operators call once per row, as
    {!Eval_filter} does for a predicate and {!Eval_nested_loop_join} for a
    join's condition. Name lookups and operator dispatch happen once, when the
    closure is built; each call then does only array indices and structural
    comparisons, except that a subquery runs its plan once per call. A whole
    query that is an expression is evaluated once, outside any row.

    Out of scope: checking the expression. {!Dovetail_plan.Typecheck} is the
    home for kind discipline and column resolution, and callers are expected to
    have run it. The expression type and its printing stay in [core]; this
    module lives in [execution] because evaluating a subquery runs a plan. *)

module Plan := Dovetail_plan
open Dovetail_core

val resolve :
  eval_subquery:Eval_recurse.eval_subquery ->
  enclosing:Row.t list ->
  Row.kind ->
  Plan.Physical.t Expression.t ->
  Row.value ->
  bool
(** [resolve ~eval_subquery ~enclosing row_kind expression] returns a closure
    that evaluates [expression] against a single row of kind [row_kind] as a
    boolean predicate. [resolve] does no validation of its own: it walks
    [expression] once, looks each [Column] up, and assembles operator closures.
    [And] and [Or] short-circuit, reading their right operand only when the left
    one doesn't decide the result.

    [enclosing] holds the rows around the one being evaluated, innermost first,
    as for a predicate inside a subquery; it is empty at the top level. Names
    resolve by {!Row.find_in_scope}, so a qualified name can reach an enclosing
    row. A column of an enclosing row is read once, when the closure is built,
    so the closure must be rebuilt when the enclosing rows change.

    An [Exists] runs its subquery through [eval_subquery] once per row, with
    that row pushed onto [enclosing], and is true when the subquery yields any
    row. Each run rebuilds the subquery's own closures, as the rule above
    requires. An [In] runs its subquery the same way, and is true when a row's
    single value equals the [In]'s value, which is read from the row first. Both
    stop reading the subquery's rows once the answer is known. An [Only] runs
    its subquery the same way, and is the single value of its single row.

    Raises [Failure] when an [Only]'s subquery yields no rows or several, as in
    ["only: expected one row, got 3"].

    Pre: [expression] has been validated by {!Dovetail_plan.Typecheck} against
    [row_kind]. Every column resolves uniquely, every [Compare]'s operands agree
    on kind (and ordering operators only see ordered kinds), every [And] / [Or]
    / [Not] operand is [Bool], every [In]'s subquery has one attribute of its
    value's kind, every [Only]'s subquery has one attribute, and the whole
    expression is [Bool]. The closure fails with [assert false] if a violation
    reaches it. *)

val evaluate :
  eval_subquery:Eval_recurse.eval_subquery ->
  Plan.Physical.t Expression.t ->
  Scalar.value
(** [evaluate ~eval_subquery expression] is the value of [expression] outside
    any row, as for a whole query that is an expression, such as [1 = 1] or
    [only(r)]. It is any scalar, not only a [Bool]. Subqueries run through
    [eval_subquery] as for {!resolve}, inside a row with no attributes.

    Raises [Failure] as {!resolve}'s closure does.

    Pre: [expression] has been validated by {!Dovetail_plan.Typecheck} with no
    rows in scope, so it holds no [Column], and otherwise as for {!resolve},
    except that its kind may be any scalar kind. *)
