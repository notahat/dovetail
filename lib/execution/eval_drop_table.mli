(** The physical [Drop_table] operator.

    Removes a table from the catalog and storage. Out of scope: any cascade to
    dependent objects — there are none in the model today. *)

open Dovetail_core

val evaluate :
  [ `Read | `Write ] Eval_context.t ->
  table_name:string ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate context ~table_name continue] drops the table and its rows with
    [Storage.Table.drop], then hands [continue] the one-row [(dropped : string)]
    result. [Plan.Typecheck] has already rejected a drop of an unknown table. *)
