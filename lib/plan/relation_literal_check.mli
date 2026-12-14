(** The checks {!Typecheck} makes on a relation literal.

    A relation literal declares its own kind, so these checks compare the
    literal's rows with that kind and never consult the schema: each cell must
    fit its attribute, and the key must be among the attributes, with no two
    rows sharing a value for it. *)

open Dovetail_core

val check :
  kind:Relation.kind -> rows:Scalar.value list list -> Typecheck_error.t list
(** [check ~kind ~rows] reports each cell whose scalar kind differs from
    [kind]'s attribute at that position, row by row in source order, then the
    key's errors: each key attribute that isn't a declared attribute, or else
    one error per key value that more than one row has.

    Pre: every row has one value per declared attribute, as each surface's
    [Lower] guarantees. *)
