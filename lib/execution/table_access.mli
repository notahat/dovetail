(** Shared storage-access helpers for the physical operators.

    The operators that touch a base table all start from a table name, which
    [Plan.Typecheck] has already checked. This module turns that name into a
    [Storage.Table.t], so the individual operator modules don't each re-derive
    it. Operators also look rows up by key through this module, which adds each
    lookup to the context's work counts.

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

val lookup_rows :
  [> `Read ] Eval_context.t ->
  Storage.Table.t ->
  (string * Scalar.value) list ->
  Row.value list
(** [lookup_rows context table key] returns the rows of [table] whose key has
    the values in [key], in key order. It adds one key lookup to the context's
    work counts. [key] can be just the start of the table's key, and then each
    row found counts as a row scanned too.

    The rows are read before this returns, so no cursor stays open.

    Pre: [key] names the first attributes of the table's key, in declared order,
    and at least one. Each value is of its attribute's kind, and not [None]. *)
