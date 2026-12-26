(** The physical [Lookup_join] operator.

    Streams the outer sub-plan, and for each outer row looks up the rows of the
    inner table that match it, by the inner's key, or the start of it, or
    through an index. An optional qualifier renames the inner, and an optional
    predicate filters the inner rows that are found. The outer sub-plan is
    evaluated through the [eval_relation] sub-plan evaluator handed in by
    {!Eval}, and the predicate's subqueries through [eval_subquery]. Out of
    scope: joins that give neither the start of the inner's key nor an attribute
    with an index — those are [Hash_join] or [Nested_loop_join]. *)

open Dovetail_core
module Plan := Dovetail_plan

val evaluate :
  eval_relation:('perm, 'a) Sub_plan_evaluator.eval_relation ->
  eval_subquery:Sub_plan_evaluator.eval_subquery ->
  'perm Eval_context.t ->
  outer:Plan.Physical.t ->
  inner_table_name:string ->
  inner_qualifier:string option ->
  inner_predicate:Plan.Physical.expression option ->
  lookup:Plan.Physical.lookup ->
  inner_position:[ `Left | `Right ] ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate ~eval_relation ~eval_subquery context ~outer ~inner_table_name
     ~inner_qualifier ~inner_predicate ~lookup ~inner_position continue] streams
    [outer], and joins each of its rows with every row of [inner_table_name]
    that [lookup] finds for it: those whose key attributes, or whose indexed
    attribute, equal the outer attributes paired with them. Rows come out in the
    outer's order, with each one's matches in key order, except that an index
    can give rows with very long keys in another order. An outer row with no
    matches is dropped, and so is one with a [none] for any of the key
    attributes, since a key is never missing.

    An inner row that [inner_predicate] rejects isn't joined. The predicate's
    names resolve in the inner row, then in the context's enclosing rows, never
    in the outer row. [inner_qualifier] replaces the qualifier of the inner's
    attributes, for both the predicate and the result, with the same
    precondition as {!Requalified_kind.of_row_kind}. [inner_position] orders the
    combined attributes: [`Left] inner-first, [`Right] outer-first.

    Each lookup is added to the context's work counts as {!Table_access} says,
    whether or not the predicate keeps what it finds. One outer row's matches
    are all read before the first of them is joined.

    Pre: [lookup] is as {!Plan.Physical.lookup} describes, and each outer
    reference in it names exactly one attribute of [outer]'s rows, as
    {!Plan.Join_choice} and {!Plan.Typecheck} guarantee. A reference that
    doesn't fails with [assert false]. *)
