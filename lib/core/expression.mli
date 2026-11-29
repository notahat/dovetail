(** Expression tree used in predicate positions across the IRs.

    An [Expression.t] is an algebraic expression that produces a {!Scalar.value}
    when evaluated against a {!Row.value}. The tree's leaves are literals and
    column references; its internal nodes are comparisons and boolean
    composition ([and], [or], [not]). Column references carry a
    {!Row.column_reference} so a qualifier (set when a cross product or join
    exposes same-named columns from different inputs) is preserved end to end.

    Both {!Logical.Restrict} and {!Physical.Filter} carry an [Expression.t];
    expressions refer to columns by name so they stay human-readable for
    debugging and EXPLAIN-style introspection. Mapping names to row positions
    and evaluating an expression are executor concerns, handled by
    [Eval_expression] in the [execution] library; this module holds the type and
    its printing.

    "Predicate" is the role an expression plays at the top of a
    {!Logical.Restrict} or {!Physical.Filter}: it must have kind {!Scalar.Bool}.
    Typecheck enforces that, so a standalone [Bool]-kinded column or literal is
    a valid predicate ([restrict active]) while a non-[Bool] expression at that
    position is rejected. *)

(** Comparison operator.

    {!Equal} and {!NotEqual} apply to any pair of operands whose kinds agree;
    the four ordering operators are defined only for kinds with a meaningful
    order -- {!Scalar.Int64} (numeric) and {!Scalar.String} (lexicographic by
    byte). Typecheck rejects an ordering operator on {!Scalar.Bool} operands. *)
type comparison_op =
  | Equal
  | NotEqual
  | Less
  | LessEqual
  | Greater
  | GreaterEqual

(** An expression node. *)
type t =
  | Literal of Scalar.value  (** A constant value. *)
  | Column of Row.column_reference
      (** A reference to a column in the surrounding row kind. The qualifier is
          set when the schema exposes same-named columns from different inputs.
      *)
  | Compare of { left : t; op : comparison_op; right : t }
      (** A comparison of two sub-expressions. The two sides' kinds must agree;
          the comparison's own kind is {!Scalar.Bool}. *)
  | And of t * t
      (** Boolean conjunction of two sub-expressions. Both operands must be of
          kind {!Scalar.Bool}. Evaluation goes left to right and short-circuits:
          the right operand is only read when the left is true. *)
  | Or of t * t
      (** Boolean disjunction of two sub-expressions. Both operands must be of
          kind {!Scalar.Bool}. Evaluation short-circuits the same way: the right
          operand is only read when the left is false. *)
  | Not of t
      (** Boolean negation of a sub-expression. The operand must be of kind
          {!Scalar.Bool}. *)

val format : Format.formatter -> t -> unit
(** [format formatter expression] writes a single-line, source-like rendering of
    [expression] to [formatter]. Column references render in the dotted form
    when qualified ([users.id]) and bare otherwise; string literals are
    double-quoted (no escape handling); comparisons render as [left <op> right].
    The output is meant for EXPLAIN-style debug printing, not for round-tripping
    back through the parser. *)
