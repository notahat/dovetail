(** A kind-tagged stream of rows produced by query evaluation.

    A relation is the runtime representation of intermediate and final query
    results: a {!kind} describing the row shape and refinements, paired with a
    lazy [Seq.t] of {!Row.value} in that shape. The phantom [`Set] / [`Bag] tag
    declares whether the relation has duplicate-elimination semantics, allowing
    the type system to reject combinations that would silently change those
    semantics. Each operator's evaluator picks the tag for the relations it
    produces.

    Relations are tied to the transaction that produced their [value] sequence.
    The sequence must be consumed before the transaction's callback returns;
    using a relation outside its originating transaction's scope is undefined
    behaviour and not statically prevented. *)

(** A constraint that a relation's contents must satisfy, beyond its row shape.
    The list of refinements on a {!kind} grows as new kinds of constraint arrive
    (uniqueness, check expressions, cardinality bounds, …); for now only the
    primary key is represented.

    Each reference in a [Primary_key] has exactly the qualifier and name of one
    of the relation's attributes. A bare reference names an attribute with no
    qualifier, rather than any attribute with that name, so a key is never
    ambiguous when attributes share a bare name. Anything that changes an
    attribute's qualifier or name must change the key to match. *)
type refinement = Primary_key of Row.attribute_reference list

type kind = { row_kind : Row.kind; refinements : refinement list }
(** The shape and refinements of a relation: a {!Row.kind} declaring the row
    layout, plus zero or more {!refinement}s constraining the contents.

    Storage saves kinds, so changing this type, or any type it contains, needs a
    new version in storage's [Format_version]. *)

type 'tag t = {
  kind : kind;
  value : Row.value Seq.t;
}
  constraint 'tag = [< `Set | `Bag ]
(** A relation tagged with its multiplicity semantics: a {!kind} describing the
    row shape and refinements, plus a lazy sequence of rows in that shape. *)

val primary_key_references : kind -> Row.attribute_reference list
(** [primary_key_references kind] returns references to the primary-key
    attributes from [kind]'s refinements, in declared order, or the empty list
    when no [Primary_key] refinement is present. Unlike {!primary_key_fields},
    it doesn't need the attributes to exist. *)

val primary_key_fields : kind -> (int * Row.attribute) list
(** [primary_key_fields kind] returns the attributes that make up [kind]'s
    primary key, in declared order, each with its zero-based position in the
    row. Empty when [kind] has no key.

    Pre: every key attribute is one of [kind]'s attributes, which typechecking a
    plan guarantees. A violation fails with [assert false]. *)

val requalify_kind : qualifier:string -> kind -> (kind, string) result
(** [requalify_kind ~qualifier kind] returns [kind] with every qualifier, in its
    attributes and its key alike, replaced by [qualifier]. Returns
    [Error message] if two attributes share a bare name, as
    {!Row.requalify_kind} does. *)

val concatenated_kind : Row.kind -> Row.kind -> kind
(** [concatenated_kind left right] is the kind of a relation whose rows are a
    [left] row followed by a [right] row, as a join or cross product produces.
    The result has no refinements: a key of either input doesn't identify the
    combined rows, so a derived relation keeps none. *)

val split_row : kind -> Row.value -> Scalar.value list * Scalar.value list
(** [split_row kind row] returns [(primary_key_values, non_primary_key_values)],
    where [primary_key_values] are the values at the primary-key attributes (in
    primary-key order) and [non_primary_key_values] are the values at the
    remaining attributes (in attribute order). Raises [Invalid_argument] if
    [row] does not have the right length for [kind]. *)

val assemble_row :
  kind ->
  primary_key_values:Scalar.value list ->
  non_primary_key_values:Scalar.value list ->
  Row.value
(** [assemble_row kind ~primary_key_values ~non_primary_key_values] is the
    inverse of {!split_row}: it interleaves the two value lists according to the
    kind's primary key to produce a row in attribute order. Raises
    [Invalid_argument] if either list has the wrong length. *)
