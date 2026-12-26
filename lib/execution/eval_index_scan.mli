(** The physical [Index_scan] operator.

    Streams the rows of a base table that are in a range of one of its indexes,
    as {!Eval_full_scan} streams all of them. Out of scope: conditions that
    aren't part of the range, which a [Filter] above checks. *)

open Dovetail_core

val evaluate :
  [> `Read ] Eval_context.t ->
  table_name:string ->
  index:Index.t ->
  range:Attribute_range.t ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate context ~table_name ~index ~range continue] opens a cursor over
    [index] for the duration of [continue], and hands it a [Term.Relation_value]
    of the rows of [table_name] in [range], pulled lazily. Each row pulled is
    added to the context's work counts, as {!Table_access.with_rows_in_range}
    describes, and rows outside [range] aren't. [index] and [range] must be as
    for {!Dovetail_storage.Table.with_rows_in_range}. *)
