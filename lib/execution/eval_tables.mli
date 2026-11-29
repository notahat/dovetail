(** The physical [Tables] operator.

    Lists the database's tables as a one-column relation of table names, read
    from the catalog under the active transaction. Out of scope: any column
    other than the table name. *)

module Storage := Dovetail_storage
open Dovetail_core

val evaluate :
  Storage.Engine.environment ->
  [> `Read ] Storage.Engine.transaction ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate environment transaction continue] hands [continue] a relation of
    kind [(name : string)] with one row per table, in catalog cursor order. *)
