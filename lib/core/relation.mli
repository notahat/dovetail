(** A kind-tagged stream of rows produced by query evaluation.

    A relation is the runtime representation of intermediate and final query
    results: a {!kind} describing the row shape and refinements, paired with a
    lazy [Seq.t] of {!Row.value} in that shape.

    The phantom [`Set] / [`Bag] tag is there to record whether a relation
    eliminates duplicates, so that the type system can reject combinations that
    would silently change that. Nothing narrows it yet: the evaluator types
    every relation as [[ `Set | `Bag ]]. It is kept for when set and bag
    semantics diverge, so that the operators already carry it.

    Relations are tied to the transaction that produced their [value] sequence.
    The sequence must be consumed before the transaction's callback returns;
    using a relation outside its originating transaction's scope is undefined
    behaviour and not statically prevented.

    The sequence may be readable only once. A relation read from storage streams
    from a live cursor, so a second pass yields no rows. An operator that needs
    its input more than once materialises it first, as the nested-loop join does
    with its right side. *)

(** A refinement: a rule a relation's contents follow, beyond their row shape.
    The kinds of refinement may grow (check expressions, cardinality bounds, …);
    for now there is only the key. Requiring other attributes to be unique would
    add another key, not a new kind of refinement (see
    [docs/standards/data-model.md]).

    Each reference in a [Key] has exactly the qualifier and name of one of the
    relation's attributes. A bare reference names an attribute with no
    qualifier, rather than any attribute with that name, so a key is never
    ambiguous when attributes share a bare name. Anything that changes an
    attribute's qualifier or name must change the key to match. *)
type refinement = Key of Row.attribute_reference list

type kind = { row_kind : Row.kind; refinements : refinement list }
(** The shape and refinements of a relation: a {!Row.kind} declaring the row
    layout, plus zero or more {!refinement}s constraining the contents.

    Storage saves kinds in table declarations, so changing this type, or any
    type it contains, needs a new version in storage's [Format_version]. *)

type 'tag t = {
  kind : kind;
  value : Row.value Seq.t;
}
  constraint 'tag = [< `Set | `Bag ]
(** A relation tagged with its multiplicity semantics: a {!kind} describing the
    row shape and refinements, plus a lazy sequence of rows in that shape. *)

val key_references : kind -> Row.attribute_reference list
(** [key_references kind] returns references to the key attributes from [kind]'s
    refinements, in declared order, or the empty list when no [Key] refinement
    is present. Unlike {!key_attributes}, it doesn't need the attributes to
    exist. *)

val key_names : kind -> string list
(** [key_names kind] is {!key_references} without the qualifiers. A stored
    table's attributes all have the same qualifier, so there the bare names are
    enough. *)

val key_attributes : kind -> (int * Row.attribute) list
(** [key_attributes kind] returns the attributes that make up [kind]'s key, in
    declared order, each with its zero-based position in the row. Empty when
    [kind] has no key.

    Pre: every key attribute is one of [kind]'s attributes. Whatever builds
    [kind] guarantees it: a surface's [Lower] checks a key the user wrote, and
    an operator that drops a key attribute drops the key. A violation fails with
    [assert false]. *)

val requalify_kind : qualifier:string -> kind -> (kind, string) result
(** [requalify_kind ~qualifier kind] returns [kind] with every qualifier, in its
    attributes and its key alike, replaced by [qualifier]. Returns
    [Error message] if two attributes share a bare name, as
    {!Row.requalify_kind} does. *)

val concatenated_kind : Row.kind -> Row.kind -> kind
(** [concatenated_kind left right] is the kind of a relation whose rows are a
    [left] row followed by a [right] row, as a join or cross product produces.
    The result has no refinements: a key of either input doesn't identify the
    combined rows, so the combined relation keeps none. *)

val split_row : kind -> Row.value -> Scalar.value list * Scalar.value list
(** [split_row kind row] returns [(key_values, non_key_values)], where
    [key_values] are the values at the key attributes (in declared order) and
    [non_key_values] are the values at the remaining attributes (in attribute
    order). Raises [Invalid_argument] if [row] does not have the right length
    for [kind]. *)

val assemble_row :
  kind ->
  key_values:Scalar.value list ->
  non_key_values:Scalar.value list ->
  Row.value
(** [assemble_row kind ~key_values ~non_key_values] is the inverse of
    {!split_row}: it interleaves the two value lists according to the kind's key
    to produce a row in attribute order. Raises [Invalid_argument] if either
    list has the wrong length. *)
