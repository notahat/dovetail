(** The physical [Key_range_scan] operator.

    Streams the rows of a base table that are in a range of its key, as
    {!Eval_full_scan} streams all of them. Out of scope: conditions that aren't
    part of the range, which a [Filter] above checks. *)

open Dovetail_core

val evaluate :
  [> `Read ] Eval_context.t ->
  table_name:string ->
  range:Attribute_range.t ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate context ~table_name ~range continue] opens a cursor over the rows
    of [table_name] in [range] for the duration of [continue], and hands it a
    [Term.Relation_value] whose rows are pulled lazily from the live cursor.
    Each row pulled is added to the context's work counts, and rows outside
    [range] aren't. [range] must fit the table's key, as for
    {!Dovetail_storage.Table.with_rows_in_range}. *)
