(** The physical [Index_scan] operator.

    Streams the rows of a base table that have one value for an indexed
    attribute, as {!Eval_full_scan} streams all of them. The index only says
    which rows they are, so each one is then looked up by its key. Out of scope:
    the query's other conditions, which a [Filter] above checks. *)

open Dovetail_core

val evaluate :
  [> `Read ] Eval_context.t ->
  table_name:string ->
  attribute_name:string ->
  value:Scalar.value ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate context ~table_name ~attribute_name ~value continue] opens a
    cursor over the index for the duration of [continue], and hands it a
    [Term.Relation_value] of the rows of [table_name] whose [attribute_name] is
    [value], pulled lazily. Each row pulled adds one key lookup to the context's
    work counts. The attribute must have an index, and [value] must fit it, as
    for {!Dovetail_storage.Table.with_rows_by_index}. *)
