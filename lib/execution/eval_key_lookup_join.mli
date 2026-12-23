(** The physical [Key_lookup_join] operator.

    Streams the outer sub-plan and probes the inner table's storage once per
    outer row, joining on the inner's key, which must be a single attribute. An
    optional qualifier renames the inner, and an optional predicate filters the
    inner rows the probes find. The outer sub-plan is evaluated through the
    [eval_relation] sub-plan evaluator handed in by {!Eval}, and the predicate's
    subqueries through [eval_subquery]. Out of scope: joins not keyed on the
    inner's key — those are [Hash_join] or [Nested_loop_join]. *)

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
  outer_key_reference:Row.attribute_reference ->
  inner_position:[ `Left | `Right ] ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate ~eval_relation ~eval_subquery context ~outer ~inner_table_name
     ~inner_qualifier ~inner_predicate ~outer_key_reference ~inner_position
     continue] streams [outer] and probes [inner_table_name] by each outer row's
    value at [outer_key_reference], adding each probe to the context's work
    counts. A hit yields one combined row, unless [inner_predicate] rejects the
    inner row; a rejected row or a miss drops the outer row. The predicate's
    names resolve in the inner row, then in the context's enclosing rows, never
    in the outer row. A rejected row still counts as a probe. [inner_qualifier]
    replaces the qualifier of the inner's attributes, for both the predicate and
    the result, with the same precondition as {!Requalified_kind.of_row_kind}.
    [inner_position] orders the combined attributes: [`Left] inner-first,
    [`Right] outer-first. [outer_key_reference] must resolve to an attribute of
    [outer]'s rows of the same kind as the inner table's key, or that kind made
    optional, and that key must be a single attribute. [Plan.Join_choice] and
    [Plan.Typecheck] guarantee both. An outer row whose value there is [none]
    matches nothing, since a key is never missing, so it is dropped. *)
