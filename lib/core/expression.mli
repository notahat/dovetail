(** Expression tree used in predicate positions in logical and physical plans.

    An [Expression.t] is an algebraic expression that produces a {!Scalar.value}
    when evaluated against a {!Row.value}. The tree's leaves are literals and
    attribute references; its internal nodes are comparisons and boolean
    composition ([and], [or], [not]), plus [exists], [in] and [only], which hold
    a subquery's plan. Attribute references carry a {!Row.attribute_reference}
    so a qualifier is preserved end to end.

    A restrict's predicate, a join's predicate and a whole query that is an
    expression are all [Expression.t]s; expressions refer to attributes by name
    so they stay human-readable for debugging and EXPLAIN-style introspection.
    Mapping names to row positions and evaluating an expression are executor
    concerns, handled by [Eval_expression] in the [execution] library; this
    module holds the type and its printing.

    "Predicate" is the role an expression plays at the top of a
    {!Logical.Restrict} or {!Physical.Filter}: it must have kind {!Scalar.Bool}.
    Typecheck enforces that, so a standalone [Bool]-kinded attribute or literal
    is a valid predicate ([restrict active]) while a non-[Bool] expression at
    that position is rejected. *)

(** Comparison operator.

    {!Equal} and {!Not_equal} apply to any pair of operands whose kinds are
    {!Scalar.comparable}, so [T] against [T?] is allowed. The four ordering
    operators are defined only for {!Scalar.Int64} (numeric), {!Scalar.String}
    (lexicographic by byte) and {!Scalar.Uuid} (by byte): typecheck rejects them
    on {!Scalar.Bool} or any optional kind. *)
type comparison_operator =
  | Equal
  | Not_equal
  | Less
  | Less_equal
  | Greater
  | Greater_equal

(** An expression node. ['plan] is the type of a subquery's plan, so the logical
    and physical plans can each hold their own plans inside expressions while
    sharing one expression language. *)
type 'plan t =
  | Literal of Scalar.value  (** A constant value. *)
  | Attribute_reference of Row.attribute_reference
      (** A reference to an attribute in the surrounding row kind. The qualifier
          is set when the user wrote one, as in [users.id], or when a rewrite
          added one. Without a qualifier, the reference matches by name alone,
          as {!Row.find_attribute} does. *)
  | Compare of {
      left : 'plan t;
      operator : comparison_operator;
      right : 'plan t;
    }
      (** A comparison of two sub-expressions, whose kinds must be as
          {!comparison_operator} says. The comparison's own kind is
          {!Scalar.Bool}. *)
  | And of 'plan t * 'plan t
      (** Boolean conjunction of two sub-expressions. Both operands must be of
          kind {!Scalar.Bool}. Evaluation goes left to right and short-circuits:
          the right operand is only read when the left is true. *)
  | Or of 'plan t * 'plan t
      (** Boolean disjunction of two sub-expressions. Both operands must be of
          kind {!Scalar.Bool}. Evaluation short-circuits the same way: the right
          operand is only read when the left is false. *)
  | Not of 'plan t
      (** Boolean negation of a sub-expression. The operand must be of kind
          {!Scalar.Bool}. *)
  | Exists of 'plan
      (** Whether a subquery returns any rows. The subquery is a relation plan
          evaluated inside the row the expression is evaluated against, and its
          names can refer to that row by qualifier. A subquery that doesn't
          refer to that row gives the same answer for every row, so it may run
          only once. The kind is {!Scalar.Bool}. *)
  | In of { value : 'plan t; subquery : 'plan }
      (** Whether [value] appears in a subquery's single attribute. The subquery
          is evaluated inside the row, as for {!Exists}, and its attribute's
          kind must agree with [value]'s. The kind is {!Scalar.Bool}. *)
  | Only of 'plan
      (** The single value of a subquery with one attribute and one row. The
          subquery is evaluated inside the row, as for {!Exists}, and its
          attribute's kind is the expression's kind. Evaluation fails when the
          subquery yields any other number of rows. *)
  | Default of { value : 'plan t; default : 'plan t }
      (** [value], or [default] when [value] is [none], written
          [value ?? default]. [value] must be optional and [default]'s kind must
          fit it; the expression's kind is [default]'s, or [value]'s when
          [default] is the literal [none]. [default] is only read when [value]
          is [none]. *)

val map_subqueries : ('a -> 'b) -> 'a t -> 'b t
(** [map_subqueries map_plan expression] rebuilds [expression] with every
    subquery plan passed through [map_plan], as translating a logical plan to a
    physical one does. *)

val subqueries : 'plan t -> 'plan list
(** [subqueries expression] lists the subquery plans [expression] holds, left to
    right, as plan printing shows them. Subqueries nested inside a subquery's
    own plan are not included. *)

val attribute_references : 'plan t -> Row.attribute_reference list
(** [attribute_references expression] lists the attribute references
    [expression] holds, left to right, repeating any that appear more than once.
    References inside a subquery's plan are not included, even those that refer
    to the row [expression] is evaluated against. So the list only covers
    everything [expression] reads from that row when {!subqueries} is empty. *)

val map_attribute_references :
  (Row.attribute_reference -> Row.attribute_reference) -> 'plan t -> 'plan t
(** [map_attribute_references map_reference expression] rebuilds [expression]
    with each reference that {!attribute_references} lists passed through
    [map_reference]. Each is mapped once, so swapping two names works.
    References inside a subquery's plan are left alone, even those that refer to
    the row [expression] is evaluated against. So this only renames everything
    [expression] reads from that row when {!subqueries} is empty. *)

val flatten_conjunction : 'plan t -> 'plan t list
(** [flatten_conjunction expression] lists the conjuncts of [expression], the
    parts joined by [and], from left to right. However the [and]s are nested,
    the list is flat: [(a and b) and c] and [a and (b and c)] both give
    [[a; b; c]]. An expression that isn't an [and] is its own only conjunct. *)

val build_conjunction : 'plan t list -> 'plan t option
(** [build_conjunction conjuncts] joins [conjuncts] with [and], keeping their
    order and nesting to the left as the parsers do. It is [None] when there are
    no conjuncts, so the caller can leave out the operator that would have held
    them. *)

val find_first_conjunct :
  ('plan t -> 'matched option) ->
  'plan t list ->
  ('matched * 'plan t list) option
(** [find_first_conjunct try_match conjuncts] finds the first of [conjuncts]
    that [try_match] recognises. Returns what [try_match] gave for it, with the
    other conjuncts in their order, or [None] if it recognises none. A plan
    rewrite uses this to take the conjunct that its operator covers, and leave
    the rest for a filter. *)

val format : Format.formatter -> 'plan t -> unit
(** [format formatter expression] writes a single-line, source-like rendering of
    [expression] to [formatter]. Attribute references render in the dotted form
    when qualified ([users.id]) and bare otherwise; string literals are
    double-quoted, as {!Scalar.format} writes them; comparisons render as
    [left <operator> right]. A subquery renders as [exists(...)],
    [value in (...)] or [only(...)], since [core] can't print a plan; plan
    printing shows the subquery's plan separately. The output is meant for
    EXPLAIN-style debug printing, not for round-tripping back through the
    parser. *)
