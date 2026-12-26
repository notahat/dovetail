(** Shared storage-access helpers for the physical operators.

    The operators that touch a base table all start from a table name, which
    [Plan.Typecheck] has already checked. This module turns that name into a
    [Storage.Table.t], so the individual operator modules don't each re-derive
    it. Operators also find rows through a table's indexes with this module, and
    it adds what they read to the context's work counts.

    Out of scope: any operator logic, and any recursion into sub-plans — that
    lives in the operator modules and {!Eval}. *)

open Dovetail_core
module Storage := Dovetail_storage

val find_table : [> `Read ] Eval_context.t -> string -> Storage.Table.t
(** [find_table context table_name] returns the stored table named [table_name].
    [Plan.Typecheck] guarantees the catalog has every referenced table, so a
    missing one is an internal invariant violation (raises via [assert false]).
*)

val lookup_row :
  [> `Read ] Eval_context.t ->
  Storage.Table.t ->
  Scalar.value list ->
  Row.value option
(** [lookup_row context table key_values] returns the row of [table] whose key
    is [key_values], or [None] when there is no such row. Either way it adds one
    key lookup to the context's work counts. [key_values] must fit the table's
    key, as for {!Storage.Table.lookup}. *)

val with_rows_in_range :
  [> `Read ] Eval_context.t ->
  Storage.Table.t ->
  Index.t ->
  Attribute_range.t ->
  (Row.value Seq.t -> 'a) ->
  'a
(** [with_rows_in_range context table index range continue] is
    {!Storage.Table.with_rows_in_range}, adding each row to the context's work
    counts as it's pulled. That's a row scanned if [index] holds the rows, and
    otherwise a key lookup, since the row is then looked up by its key.

    Pre: as for {!Storage.Table.with_rows_in_range}. *)

val lookup_rows :
  [> `Read ] Eval_context.t ->
  Storage.Table.t ->
  Index.t ->
  (string * Scalar.value) list ->
  Row.value list
(** [lookup_rows context table index equalities] returns the rows of [table]
    that have the values in [equalities], found through [index]. It adds one key
    lookup to the context's work counts for the search. If the index could find
    several rows, each one it finds is added too, as {!with_rows_in_range} does.

    The rows are read before this returns, so no cursor stays open.

    Pre: [equalities] is for at least one attribute, and otherwise as for
    {!Storage.Table.with_rows_in_range}. *)
