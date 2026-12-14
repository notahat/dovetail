(** Database values.

    [Scalar.value] is a runtime value: one of the supported types, carrying its
    payload. [Scalar.kind] is the static tag used in row and relation kinds to
    declare the type of an attribute. The two are deliberately separated so
    kinds can be described without committing to any particular value.

    The constructor names ([Int64], [String], [Bool], [Uuid]) are shared between
    the two types. OCaml's type-directed disambiguation picks the right one in
    nearly every realistic call site; the rare ambiguous position (a bare
    constructor in a list or tuple with no surrounding type) needs an
    annotation.

    {!format} renders a value for diagnostic output where its boundary needs to
    be visible: printed plans, error messages and test failure diffs. It does
    not escape quotes, so its output is not always valid input. Query results
    print elsewhere: the RA printer ([Surface_ra.Printer]) writes literals that
    paste back as input, and the SQL table ([Frontend.Sql_table]) shows strings
    without quotes. *)

(** The static kind of a value, used in row and relation kinds to declare the
    type of an attribute. [Optional kind] is a [kind] whose value may be
    missing, written [T?] at the surface. Only one level is meant: an
    [Optional (Optional _)] is never built.

    Saved in table kinds, so changing this type needs a new version in storage's
    [Format_version], unless the change keeps existing data readable: [Marshal]
    numbers constant and non-constant constructors separately, so adding the
    first non-constant constructor, or appending one, leaves the stored forms of
    the others unchanged. Reordering constructors never does. *)
type kind = Int64 | String | Bool | Uuid | Optional of kind

(** A runtime value. [None] is a missing value, written [none] at the surface.
    It has no kind of its own: it fits any optional kind, and takes its kind
    from where it's used, such as the attribute it's in. A present value in an
    optional attribute is the plain value, with no wrapper, so [None = None] and
    a [T] equals the same [T] in a [T?] attribute.

    OCaml's polymorphic comparison works on every value: [Uuidm.t] is the UUID's
    16 bytes, so [Uuid]s compare by their bytes, as their standard orders them.

    Saved in rows, so changing this type needs a new version in storage's
    [Format_version], unless the change keeps existing data readable, as for
    {!kind}: [None] is the only constant constructor, so adding it left the
    stored forms of the others unchanged. *)
type value =
  | Int64 of int64
  | String of string
  | Bool of bool
  | Uuid of Uuidm.t
  | None

val kind_of : value -> kind
(** [kind_of value] returns the static {!kind} that classifies [value], which
    must be present.

    @raise Invalid_argument
      on [None], which has no kind of its own. Callers check for it first. *)

val fits : expected:kind -> value -> bool
(** [fits ~expected value] is whether [value] may go where a value of kind
    [expected] is required: [None] when [expected] is optional, and a present
    value when {!accepts} takes its kind. *)

val accepts : expected:kind -> kind -> bool
(** [accepts ~expected actual] is whether a value of kind [actual] may go where
    a value of kind [expected] is required, as when inserting into an attribute
    or writing a cell under a typed heading. The check is one-way: callers must
    pass the required kind as [expected]. The same kind is accepted, and so is
    [T] where [Optional T] is expected, since a present value needs no
    conversion. [Optional T] is never accepted where [T] is expected. *)

val comparable : kind -> kind -> bool
(** [comparable left right] is whether values of kinds [left] and [right] may be
    compared for equality, as by [=], [<>] or [in]. The check is symmetric:
    either kind is accepted where the other is expected, so [T] and [Optional T]
    are comparable in either order. Whether the kinds have an order is a
    separate question for the caller. *)

val kind_to_string : kind -> string
(** Render a kind as its surface-syntax keyword: [int64], [string], [bool] or
    [uuid], followed by [?] for an optional kind, as in [string?]. This is the
    one spelling a user sees for a type, in result headings and error messages
    alike. *)

val format : Format.formatter -> value -> unit
(** [format formatter value] writes [value] to [formatter] in source-like form:
    [Int64] as bare digits (with leading [-] for negatives), [String] wrapped in
    double quotes with no escape processing, [Bool] as the lowercase keyword
    [true] or [false], [Uuid] as bare lower-case hex digits and hyphens, and
    [None] as the keyword [none]. A string containing a double quote or a
    backslash does not round-trip: the RA parser reads backslash escapes for
    both, but [format] writes the text unchanged. *)

val to_string : value -> string
(** [to_string value] is [Format.asprintf "%a" format value]. Convenience for
    callers that want a string rather than a formatter target -- error messages,
    test diffs, single-value rendering. *)
