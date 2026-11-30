(** Shared storage-access helpers for the physical operators.

    The operators that touch a base table all start from a table name, which
    [Plan.Typecheck] has already checked. This module turns that name into a
    [Storage.Table.t], or into a relation streaming the table's rows, so the
    individual operator modules don't each re-derive it. Operators also read
    rows through this module, which adds each read to a {!Work_counts.t}.

    Out of scope: any operator logic, and any recursion into sub-plans — that
    lives in the operator modules and {!Eval}. *)

open Dovetail_core
module Storage := Dovetail_storage

val find_table :
  Storage.Engine.environment ->
  [> `Read ] Storage.Engine.transaction ->
  string ->
  Storage.Table.t
(** [find_table environment transaction table_name] returns the stored table
    named [table_name]. [Plan.Typecheck] guarantees the catalog has every
    referenced table, so a missing one is an internal invariant violation
    (raises via [assert false]). *)

val build_table_relation :
  work_counts:Work_counts.t ->
  Storage.Engine.environment ->
  [> `Read ] Storage.Engine.transaction ->
  table_name:string ->
  (_ Relation.t -> 'a) ->
  'a
(** [build_table_relation ~work_counts environment transaction ~table_name
     continue] opens a cursor over [table_name]'s storage for the duration of
    [continue] and hands it a relation whose [value] seq pulls rows directly
    from the live cursor, adding each one to [work_counts] as it is pulled. The
    relation is valid only while [continue] runs. The multiplicity tag is left
    polymorphic; callers commit to [`Bag] (a full scan) or [`Set] (the catalog
    source) at the call site. *)

val lookup_row :
  work_counts:Work_counts.t ->
  Storage.Table.t ->
  [> `Read ] Storage.Engine.transaction ->
  int64 ->
  Row.value option
(** [lookup_row ~work_counts table transaction key] returns the row of [table]
    whose primary key is [key], or [None] when there is no such row. Either way
    it adds one key lookup to [work_counts]. *)
