(** Evaluation of an {!Dovetail_core.Expression.t} against a row.

    Turns an expression into a closure the operators call once per row, as
    {!Eval_filter} does for a predicate and {!Eval_nested_loop_join} for a
    join's condition. Name lookups and operator dispatch happen once, when the
    closure is built; each call then does only array indices and structural
    comparisons.

    Out of scope: checking the expression. {!Dovetail_plan.Typecheck} is the
    home for kind discipline and column resolution, and callers are expected to
    have run it. The expression type and its printing stay in [core]; this
    module lives in [execution] because evaluating an expression will need to
    run plans once expressions can contain subqueries. *)

module Plan = Dovetail_plan
module Expression = Dovetail_core.Expression
module Row = Dovetail_core.Row

val resolve :
  enclosing:Row.t list ->
  Row.kind ->
  Plan.Physical.t Expression.t ->
  Row.value ->
  bool
(** [resolve ~enclosing row_kind expression] returns a closure that evaluates
    [expression] against a single row of kind [row_kind] as a boolean predicate.
    [resolve] does no validation of its own: it walks [expression] once, looks
    each [Column] up, and assembles operator closures. [And] and [Or]
    short-circuit, reading their right operand only when the left one doesn't
    decide the result.

    [enclosing] holds the rows around the one being evaluated, innermost first,
    as for a predicate inside a subquery; it is empty at the top level. Names
    resolve by {!Row.find_in_scope}, so a qualified name can reach an enclosing
    row. A column of an enclosing row is read once, when the closure is built,
    so the closure must be rebuilt when the enclosing rows change.

    Pre: [expression] has been validated by {!Dovetail_plan.Typecheck} against
    [row_kind]. Every column resolves uniquely, every [Compare]'s operands agree
    on kind (and ordering operators only see ordered kinds), every [And] / [Or]
    / [Not] operand is [Bool], and the whole expression is [Bool]. The closure
    fails with [assert false] if a violation reaches it. *)
