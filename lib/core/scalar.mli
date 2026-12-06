(** Database values.

    [Scalar.value] is a runtime value: one of the supported types, carrying its
    payload. [Scalar.kind] is the static tag used in schemas to declare the type
    of a column. The two are deliberately separated so schemas can be described
    without committing to any particular value.

    The constructor names ([Int64], [String], [Bool]) are shared between the two
    types. OCaml's type-directed disambiguation picks the right one in nearly
    every realistic call site; the rare ambiguous position (a bare constructor
    in a list or tuple with no surrounding type) needs an annotation.

    {!format} is the canonical source-like renderer: bare digits for [Int64],
    double-quoted text (no escape) for [String], lowercase keywords for [Bool].
    It is intended for output where the value's boundary needs to be visible --
    pretty-printed expressions, error messages, test failure diffs. The SQL
    surface's table renderer ([Frontend.Sql_table]) chooses bare strings (no
    quotes) for cell display instead; that is a presentational decision specific
    to the table view and deliberately diverges from this canonical form. *)

(** The static kind of a value, used in schemas to declare the type of a column.
    Saved in table kinds, so changing this type needs a new version in storage's
    [Format_version]. *)
type kind = Int64 | String | Bool

(** A runtime value. Saved in rows, so changing this type needs a new version in
    storage's [Format_version]. *)
type value = Int64 of int64 | String of string | Bool of bool

val kind_of : value -> kind
(** [kind_of value] returns the static {!kind} that classifies [value]. *)

val accepts : expected:kind -> kind -> bool
(** [accepts ~expected actual] is whether a value of kind [actual] may go where
    a value of kind [expected] is required, as when inserting into a column or
    writing a cell under a typed heading. The check is one-way: callers must
    pass the required kind as [expected]. Currently only the same kind is
    accepted. *)

val comparable : kind -> kind -> bool
(** [comparable left right] is whether values of kinds [left] and [right] may be
    compared for equality, as by [=], [<>] or [in]. The check is symmetric.
    Currently only values of the same kind are comparable. Whether the kinds
    have an order is a separate question for the caller. *)

val kind_to_string : kind -> string
(** Render a kind as its surface-syntax keyword: [int64], [string] or [bool].
    This is the one spelling a user sees for a type, in result headings and
    error messages alike. *)

val format : Format.formatter -> value -> unit
(** [format formatter value] writes [value] to [formatter] in source-like form:
    [Int64] as bare digits (with leading [-] for negatives), [String] wrapped in
    double quotes with no escape processing, [Bool] as the lowercase keyword
    [true] or [false]. A string containing a double quote or a backslash does
    not round-trip: the RA parser reads backslash escapes for both, but [format]
    writes the text unchanged. *)

val to_string : value -> string
(** [to_string value] is [Format.asprintf "%a" format value]. Convenience for
    callers that want a string rather than a formatter target -- error messages,
    test diffs, single-value rendering. *)
