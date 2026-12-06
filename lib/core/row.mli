(** The row rung of the framework: a kind describes the shape, a value carries
    the cells.

    [Row.kind] is the ordered list of fields a row conforms to -- a name, a
    {!Scalar.kind}, and an optional qualifier per position. A stored table's
    fields carry the table's name as their qualifier, so rows from a scan keep
    it through cross products and joins, and [as] on a relation replaces it.
    Literals produce fields with no qualifier ([None]).

    [Row.value] is the cells themselves, in field order. An array (rather than a
    list) so column-position lookups are O(1) on the hot path. *)

type field = { name : string; kind : Scalar.kind; qualifier : string option }
(** A single column declaration: the column's name, its value kind, and an
    optional qualifier that disambiguates same-named columns across joined
    inputs. Saved as part of a {!Relation.kind}, so changing this type needs a
    new version in storage's [Format_version]. *)

type kind = field list
(** The shape of a row: an ordered list of fields. *)

type value = Scalar.value array
(** A row's cells, in field order. *)

type t = { kind : kind; value : value }
(** A row paired with the {!kind} that describes its shape. The companion to
    {!Relation.t} at the row rung: values and shapes travel together so a row
    can be printed or type-checked without separate plumbing. *)

type column_reference = { qualifier : string option; name : string }
(** A reference to a column by name, with an optional qualifier. The parser
    produces [{ qualifier = None; name }] for the bare form [name] and
    [{ qualifier = Some q; name }] for the dotted form [q.name]. Saved in a
    {!Relation.kind}'s key, so changing this type needs a new version in
    storage's [Format_version]. *)

val format_column_reference : column_reference -> string
(** Render a [column_reference] in its source form: dotted [qualifier.name] when
    qualified, bare [name] when unqualified. *)

val reference_of_field : field -> column_reference
(** [reference_of_field field] is the reference with exactly [field]'s qualifier
    and name. Comparing it with another reference tests for an exact match,
    unlike {!find_field}, where a bare name matches any qualifier. *)

val format_field_name : field -> string
(** Render a [field]'s display name in source form: dotted [qualifier.name] when
    the field carries a qualifier, bare [name] otherwise. *)

val kind_of_fields : (column_reference * Scalar.value) list -> kind
(** [kind_of_fields fields] is the kind of a row literal with [fields], each a
    reference paired with its value. Each field takes its reference's name and
    qualifier and its value's scalar kind, so [(id = 1)] yields a field with
    [qualifier = None] and [(users.id = 1)] one with [qualifier = Some "users"].

    A [none] value has no kind of its own, and a row literal has nothing else to
    give it one, so its field gets [Optional Bool] as a stand-in. The stand-in
    is never shown: typecheck rejects a row literal with a [none] everywhere but
    as the source of an insert, which takes its kinds from the table instead. *)

val repeated_bare_names : kind -> string list
(** [repeated_bare_names row_kind] lists each bare name that more than one of
    [row_kind]'s fields has, whatever their qualifiers, once each, in order of
    first appearance. Empty when every bare name is unique. Operators that match
    or requalify columns by bare name report these as collisions. *)

val requalify_kind : qualifier:string -> kind -> (kind, string) result
(** [requalify_kind ~qualifier row_kind] returns [row_kind] with every field's
    qualifier replaced by [qualifier]. Returns [Error message] if two fields
    share a bare name, since they would then collide; the message names the
    first colliding bare name, so the caller can wrap it with its own operator
    prefix. *)

val find_field : kind -> column_reference -> (int * field, string) result
(** [find_field row_kind reference] resolves [reference] against [row_kind] and
    returns the matching field's zero-based position together with the field
    record.

    Qualified references must match a field whose qualifier and name both match.
    Unqualified references must match a unique field by name; if more than one
    field has the same name, the error names the conflicting qualifiers. *)

val has_qualifier : string -> kind -> bool
(** [has_qualifier qualifier row_kind] is whether any field of [row_kind] has
    [qualifier]. A qualified name resolves against such a row, if one is in
    scope, so the row hides any enclosing row with the same qualifier. *)

type scoped_field = { depth : int; position : int; field : field }
(** Where a reference resolved within a scope: [depth] counts rows outward from
    the innermost, which is 0, and [position] is the field's zero-based position
    within that row. *)

val find_in_scope :
  kind list -> column_reference -> (scoped_field, string) result
(** [find_in_scope scope reference] resolves [reference] against [scope], a
    stack of row kinds, innermost first, as inside a subquery nested in
    enclosing rows. A single-row scope behaves as {!find_field} does.

    A bare name resolves only against the innermost row and never reaches an
    enclosing one, so it can't silently mean an outer attribute. When the
    innermost row lacks it but an enclosing row has it, the error says to
    qualify it. A qualified name resolves against the innermost row that has any
    field with that qualifier, which is how a reference reaches outward; an
    inner row with the same qualifier hides outer ones. Errors are messages
    without a prefix, for the caller to put its own in front. *)
