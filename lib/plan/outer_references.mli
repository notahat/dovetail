(** The names in a subquery that refer to an enclosing row.

    A subquery's outer references are the qualified names in its plan that don't
    refer to any of its own rows. If none of them refer to the row the
    subquery's expression is evaluated against, the subquery gives the same
    answer for every such row, so it only needs to run once.

    Each operator with an expression is checked against the row kind that
    expression is evaluated against: a name whose qualifier is in that row kind
    refers to it, since an inner row hides an outer one with the same qualifier.
    This uses the row kind at each operator, not the tables the plan scans,
    because a [Project] can drop a table's attributes, and an [as] can rename
    them, so a name for that table then refers to an enclosing row. A bare name
    never reaches an enclosing row, so it's never an outer reference. Nested
    subqueries need no extra rules: their outer references count as names in the
    expression holding them.

    This works on physical plans, after [Simplify] has moved restricts and
    [Translate] has chosen joins, since that's the plan that runs. It assumes
    the plan has passed [Typecheck], so every name refers to some row. *)

open Dovetail_core

val find :
  find_table_kind:(string -> Relation.kind option) ->
  Physical.t ->
  Row.attribute_reference list
(** [find ~find_table_kind plan] lists [plan]'s outer references, in the order
    they first appear, without repeats. [find_table_kind] supplies stored
    tables' kinds. An operator's row kind is only worked out when its expression
    has a qualified name to check. Raises [Invalid_argument] as
    {!Physical.relation_kind_of} does, if [find_table_kind] lacks a table the
    plan needs. *)
