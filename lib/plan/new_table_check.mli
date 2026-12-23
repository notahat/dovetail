(** The checks {!Typecheck} makes on the table a [Create_table] declares.

    The new table's kind must be one storage can hold, whether the create
    declares it or takes it from a seed source, and the attribute it generates,
    if any, must be one a table can generate. These checks never consult the
    schema: whether the new table's name is free is the walker's job in
    {!Typecheck}. *)

open Dovetail_core

val check : table_name:string -> Table_declaration.t -> Typecheck_error.t list
(** [check ~table_name declaration] reports every flaw in [declaration]. First
    come those in its kind: no attributes, two attributes with the same bare
    name, no key, and a key storage can't hold (more than one attribute, or an
    attribute other than [int64] or [uuid]). Then come those in its generated
    attribute: one that isn't among the attributes, or isn't a [uuid].

    Pre: the key names attributes of the table, each once. Each surface's
    [Lower] guarantees it for a key the user wrote, and {!Plan_kind} for one
    worked out from a query. *)
