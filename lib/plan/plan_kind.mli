(** The static kind of a logical sub-plan.

    {!Typecheck} needs to know what each operator's input yields before it can
    check the operator: a scalar, a row, a relation or a type, and that value's
    shape. {!Simplify} needs the same to decide where a restrict can move. This
    module derives that from a {!Logical.t} and a catalog snapshot, without
    running anything.

    Derivation is best-effort and never fails. When a sub-plan has errors of its
    own (a scan of a missing table, a [project] of an unknown attribute or onto
    a repeated attribute, a [Requalify] that would make two attributes collide,
    a [Cross_product] whose sides share attributes), the derived kind is
    degraded but well-shaped, with no two attributes sharing a qualifier and
    name, so {!Typecheck} can keep walking and report further errors below.
    Reporting the sub-plan's own errors is {!Typecheck}'s job, not this
    module's.

    This is not {!Physical.kind_of}, which computes the exact kind of a physical
    plan that has already passed typecheck. *)

open Dovetail_core

(** Coarse classification of what a [Logical.t] subtree yields. Used by the
    operator-shape preconditions (the [*_wrong_rung] errors) to describe what
    kind of value an operator's input actually has when it has the wrong one. *)
type rung = Scalar | Row | Relation | Kind

val derive : catalog:Catalog.schema -> Logical.t -> Term.kind
(** [derive ~catalog plan] is the static kind of the term [plan] hands its
    continuation, degraded as the module overview describes when [plan] has
    errors. A scan of a table missing from [catalog] yields an empty relation
    kind, and a whole query that is an expression of unknown kind (see
    {!expression_kind}), or a bare [none], yields [Bool]. A row literal's [none]
    attribute has a stand-in kind, as {!Row.kind_of_attribute_values} says. *)

val derive_relation : catalog:Catalog.schema -> Logical.t -> Relation.kind
(** [derive_relation ~catalog plan] is [plan]'s relation kind, or the empty
    relation kind when [plan] yields something other than a relation. The empty
    kind keeps an enclosing operator's checks from crashing after the wrong rung
    has been reported. *)

val rung_of : Term.kind -> rung
(** [rung_of kind] is the {!rung} of a term of kind [kind]. *)

(** What can be said of an expression's scalar kind. *)
type expression_kind =
  | Of_kind of Scalar.kind
  | Untyped_none
      (** The literal [none], which has no kind of its own and takes one from
          where it's used. Callers decide whether anything there gives it one.
      *)
  | Unknown
      (** The kind can't be worked out cleanly, and an error reported elsewhere
          says why, so callers check nothing further. *)

val expression_kind :
  catalog:Catalog.schema ->
  scope:Row.kind list ->
  Logical.t Expression.t ->
  expression_kind
(** [expression_kind ~catalog ~scope expression] is the static scalar kind of
    [expression], with its names resolved against [scope], a stack of row kinds,
    innermost first.

    It is [Unknown] when the kind can't be worked out cleanly:
    - a [Attribute] that doesn't resolve in [scope];
    - an [Only] whose subquery doesn't have exactly one attribute;
    - an [Only] whose subquery writes. Writing is an error reported on its own,
      and the write's result, such as [drop]'s [dropped], isn't a value the
      query meant to read;
    - a [??] whose left side isn't optional, or whose default doesn't fit it.

    A comparison, [and], [or], [not], [exists] or [in] is [Bool] whether or not
    its own operands check out, so one bad operand doesn't make every enclosing
    expression's kind unknown. An [Only]'s kind is its subquery's single
    attribute's, with the subquery's kind derived against [catalog]. A [??]'s
    kind is its default's, or its left side's when the default is [none]. *)

val has_same_attribute : Row.kind -> Row.attribute -> bool
(** [has_same_attribute row_kind attribute] is whether [row_kind] has an
    attribute with [attribute]'s qualifier and name. *)
