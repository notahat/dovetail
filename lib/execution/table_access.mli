(** Shared storage-access helpers for the physical operators.

    The operators that touch a base table all start from a table name, which
    [Plan.Typecheck] has already checked. This module turns that name into a
    [Storage.Table.t], or into a relation streaming the table's rows, so the
    individual operator modules don't each re-derive it. Operators also read
    rows through this module, which adds each read to the context's work counts.

    Out of scope: any operator logic, and any recursion into sub-plans — that
    lives in the operator modules and {!Eval}. *)

open Dovetail_core
module Storage := Dovetail_storage

val find_table : [> `Read ] Eval_context.t -> string -> Storage.Table.t
(** [find_table context table_name] returns the stored table named [table_name].
    [Plan.Typecheck] guarantees the catalog has every referenced table, so a
    missing one is an internal invariant violation (raises via [assert false]).
*)

val build_table_relation :
  [> `Read ] Eval_context.t -> table_name:string -> (_ Relation.t -> 'a) -> 'a
(** [build_table_relation context ~table_name continue] opens a cursor over
    [table_name]'s storage for the duration of [continue] and hands it a
    relation whose [value] seq pulls rows directly from the live cursor, adding
    each one to the context's work counts as it is pulled. The relation is valid
    only while [continue] runs. The multiplicity tag is left polymorphic;
    callers commit to [`Bag] (a full scan) or [`Set] (the catalog source) at the
    call site. *)

val lookup_row :
  [> `Read ] Eval_context.t -> Storage.Table.t -> int64 -> Row.value option
(** [lookup_row context table key] returns the row of [table] whose primary key
    is [key], or [None] when there is no such row. Either way it adds one key
    lookup to the context's work counts. *)
