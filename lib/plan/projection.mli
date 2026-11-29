(** Projection sublanguage shared across the IRs.

    A projection is an ordered list of input attributes to keep, each with an
    optional new name. Both {!Logical.Project} and {!Physical.Project} carry a
    [Projection.t]; columns are referred to by name (and optional qualifier) so
    the IR stays human-readable for debugging. Mapping references to row
    positions is an executor concern, handled by {!resolve}. *)

module Row = Dovetail_core.Row
module Relation = Dovetail_core.Relation

type item = {
  attribute : Row.column_reference;  (** The input attribute to keep. *)
  new_name : string option;
      (** The name the attribute takes in the result, or [None] to keep its own.
          A renamed attribute keeps its qualifier. *)
}
(** One attribute of a projection. *)

type t = item list
(** The ordered list of attributes to project. Order is preserved in the output
    row kind and rows. *)

val of_references : Row.column_reference list -> t
(** [of_references references] projects [references] in order, each keeping its
    own name. *)

val references : t -> Row.column_reference list
(** [references projection] is the input attribute each item of [projection]
    refers to, in order. *)

val format : Format.formatter -> t -> unit
(** [format formatter projection] writes [projection] as a comma-separated list
    of column references in their source-like form (bare [name] or qualified
    [qualifier.name]), each followed by [as new_name] when renamed. The empty
    projection renders as the empty string. Intended for EXPLAIN-style debug
    printing -- {!Physical.format} renders a [Project] operator's [columns]
    parameter through this function. *)

val resolve : Relation.kind -> t -> Relation.kind * (Row.value -> Row.value)
(** [resolve input_kind columns] returns the projected {!Relation.kind} together
    with a closure that builds the projected row.

    {!Plan.Typecheck} is the home for column resolution and duplicate-column
    detection; callers are expected to have run it. [resolve] does no validation
    of its own -- it looks each reference up against [input_kind.row_kind] and
    captures the field-order position so the per-row closure does only
    [List.length columns] array indexes.

    The returned kind has its [row_kind] in the order requested by [columns],
    each field carrying the kind and qualifier it had in [input_kind] and its
    new name, if any. It keeps the input's key when every key attribute is among
    [columns], since the projected rows are then still unique on it, and has no
    key otherwise. A kept key names each key attribute as the result does, using
    the first occurrence when an attribute is projected more than once.

    Pre: every reference in [columns] resolves uniquely against [input_kind].
    {!Plan.Typecheck} checks this; [resolve] fails with [assert false] if a
    reference doesn't resolve. *)
