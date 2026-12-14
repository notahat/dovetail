(** The checks {!Typecheck} makes on a relation kind that a literal declares or
    a new table will have, rather than one it reads from the schema, and on the
    rest of a new table's declaration.

    Two operators bring such a kind: a relation literal, whose cells must fit
    the kind it declares, with a key among its attributes that no two rows
    share, and a [Create_table], whose new table's kind must be one storage can
    hold, whether the create declares it or takes it from a seed source, and
    whose generated attribute must be one a table can generate. Neither check
    consults the schema; whether the new table's name is free is the walker's
    job in {!Typecheck}. *)

open Dovetail_core

val check_relation_literal :
  kind:Relation.kind -> rows:Scalar.value list list -> Typecheck_error.t list
(** [check_relation_literal ~kind ~rows] reports each cell whose scalar kind
    differs from [kind]'s attribute at that position, row by row in source
    order, then the key's errors: each key attribute that isn't a declared
    attribute, or else one error per key value that more than one row has.

    Pre: every row has one value per declared attribute, as each surface's
    [Lower] guarantees. *)

val check_new_table :
  table_name:string -> Table_declaration.t -> Typecheck_error.t list
(** [check_new_table ~table_name declaration] reports every flaw in the
    declaration a create gives its new table. First come those in its kind,
    whether declared or taken from a seed source: no attributes, two attributes
    with the same bare name, no key, a key attribute not among the attributes, a
    key attribute named twice, and a key storage can't hold (more than one
    attribute, or an attribute other than [int64] or [uuid]). Then come those in
    its generated attribute: one that isn't among the attributes, or isn't a
    [uuid]. *)
