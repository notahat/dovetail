(** The physical [Drop_table] operator.

    Removes a table from the catalog and storage, with its indexes. *)

open Dovetail_core

val evaluate :
  [ `Read | `Write ] Eval_context.t ->
  table_name:string ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate context ~table_name continue] drops the table, its rows and its
    indexes with [Storage.Table.drop], then hands [continue] the one-row
    [(dropped : string)] result. [Plan.Typecheck] has already rejected a drop of
    an unknown table. *)
