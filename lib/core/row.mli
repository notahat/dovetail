(** The row rung of the framework: a kind describes the shape, a value carries
    the cells.

    [Row.kind] is the ordered list of attributes a row conforms to -- a name, a
    {!Scalar.kind}, and an optional qualifier per position. A stored table's
    attributes carry the table's name as their qualifier, so rows from a scan
    keep it through cross products and joins, and [as] on a relation replaces
    it. Literals produce attributes with no qualifier ([None]).

    [Row.value] is the cells themselves, in attribute order. An array (rather
    than a list) so attribute-position lookups are O(1) on the hot path. *)

type attribute = {
  name : string;
  kind : Scalar.kind;
  qualifier : string option;
}
(** A single attribute declaration: the attribute's name, its value kind, and an
    optional qualifier that disambiguates same-named attributes across joined
    inputs. Saved as part of a {!Relation.kind}, so changing this type needs a
    new version in storage's [Format_version]. *)

type kind = attribute list
(** The shape of a row: an ordered list of attributes. *)

type value = Scalar.value array
(** A row's cells, in attribute order. *)

type t = { kind : kind; value : value }
(** A row paired with the {!kind} that describes its shape. The companion to
    {!Relation.t} at the row rung: values and shapes travel together so a row
    can be printed or type-checked without separate plumbing. *)

type attribute_reference = { qualifier : string option; name : string }
(** A reference to an attribute by name, with an optional qualifier. The parser
    produces [{ qualifier = None; name }] for the bare form [name] and
    [{ qualifier = Some q; name }] for the dotted form [q.name]. Saved in a
    {!Relation.kind}'s key, so changing this type needs a new version in
    storage's [Format_version]. *)

val attribute_reference_to_string : attribute_reference -> string
(** Render an [attribute_reference] in its source form: dotted [qualifier.name]
    when qualified, bare [name] when unqualified. *)

val has_same_attribute : kind -> attribute -> bool
(** [has_same_attribute row_kind attribute] is whether [row_kind] has an
    attribute with exactly [attribute]'s qualifier and name, whatever its kind.
*)

val reference_of_attribute : attribute -> attribute_reference
(** [reference_of_attribute attribute] is the reference with exactly
    [attribute]'s qualifier and name. Comparing it with another reference tests
    for an exact match, unlike {!find_attribute}, where a bare name matches any
    qualifier. *)

val attribute_name_to_string : attribute -> string
(** Render an [attribute]'s display name in source form: dotted [qualifier.name]
    when the attribute carries a qualifier, bare [name] otherwise. *)

val kind_of_attribute_values : (attribute_reference * Scalar.value) list -> kind
(** [kind_of_attribute_values attribute_values] is the kind of a row literal
    with [attribute_values], each a reference paired with its value. Each
    attribute takes its reference's name and qualifier and its value's scalar
    kind, so [{id: 1}] yields an attribute with [qualifier = None] and
    [{users.id: 1}] one with [qualifier = Some "users"].

    A [none] value has no kind of its own, and a row literal has nothing else to
    give it one, so its attribute gets [Optional Bool] as a stand-in. The
    stand-in is never shown: typecheck rejects a row literal with a [none]
    everywhere but as the source of an insert, which takes its kinds from the
    table instead. *)

val repeated_bare_names : kind -> string list
(** [repeated_bare_names row_kind] lists each bare name that more than one of
    [row_kind]'s attributes has, whatever their qualifiers, once each, in order
    of first appearance. Empty when every bare name is unique. Operators that
    match or requalify attributes by bare name report these as collisions. *)

val requalify_kind : qualifier:string -> kind -> (kind, string) result
(** [requalify_kind ~qualifier row_kind] returns [row_kind] with every
    attribute's qualifier replaced by [qualifier]. Returns [Error message] if
    two attributes share a bare name, since they would then collide; the message
    names the first colliding bare name, so the caller can wrap it with its own
    operator prefix. *)

val find_attribute :
  kind -> attribute_reference -> (int * attribute, string) result
(** [find_attribute row_kind reference] resolves [reference] against [row_kind]
    and returns the matching attribute's zero-based position together with the
    attribute record.

    Qualified references must match an attribute whose qualifier and name both
    match. Unqualified references must match a unique attribute by name.

    The error is a message without a prefix, for the caller to put its own in
    front: [unknown attribute "x"] when nothing matches, or
    [ambiguous: "a.id" or "b.id"], naming each match, when a bare name matches
    more than one.

    Pre: no two attributes of [row_kind] share both qualifier and name, as
    typecheck ensures for every row kind a plan builds. A qualified reference
    that matches two attributes fails with [assert false]. *)

val has_qualifier : string -> kind -> bool
(** [has_qualifier qualifier row_kind] is whether any attribute of [row_kind]
    has [qualifier]. A qualified name resolves against such a row, if one is in
    scope, so the row hides any enclosing row with the same qualifier. *)

type scoped_attribute = { depth : int; position : int; attribute : attribute }
(** Where a reference resolved within a scope: [depth] counts rows outward from
    the innermost, which is 0, and [position] is the attribute's zero-based
    position within that row. *)

val find_in_scope :
  kind list -> attribute_reference -> (scoped_attribute, string) result
(** [find_in_scope scope reference] resolves [reference] against [scope], a
    stack of row kinds, innermost first, as inside a subquery nested in
    enclosing rows. A single-row scope behaves as {!find_attribute} does.

    A bare name resolves only against the innermost row and never reaches an
    enclosing one, so it can't silently mean an outer attribute. When the
    innermost row lacks it but an enclosing row has it, the error is
    [unknown attribute "x"; qualify it to refer to an enclosing row]. A
    qualified name resolves against the innermost row that has any attribute
    with that qualifier, which is how a reference reaches outward; an inner row
    with the same qualifier hides outer ones. Other errors are worded as
    {!find_attribute}'s, also without a prefix. *)
