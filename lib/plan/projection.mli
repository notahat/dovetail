(** Projection sublanguage shared across the IRs.

    A projection is an ordered list of input attributes to keep, each with an
    optional new name. Both {!Logical.Project} and {!Physical.Project} carry a
    [Projection.t]; columns are referred to by name (and optional qualifier) so
    the IR stays human-readable for debugging. Mapping references to row
    positions is an executor concern, handled by {!project_row}. *)

open Dovetail_core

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

val result_kind : Relation.kind -> t -> Relation.kind
(** [result_kind input_kind columns] is the kind of projecting [columns] from a
    relation of kind [input_kind].

    Its [row_kind] is in the order requested by [columns], each field carrying
    the kind and qualifier it had in [input_kind] and its new name, if any. It
    keeps the input's key when every key attribute is among [columns], since the
    projected rows are then still unique on it, and has no key otherwise. A kept
    key names each key attribute as the result does, using the first occurrence
    when an attribute is projected more than once.

    Pre: every reference in [columns] resolves uniquely against [input_kind].
    {!Plan.Typecheck} checks this, and also rejects a result that repeats an
    attribute; [result_kind] fails with [assert false] if a reference doesn't
    resolve. *)

val project_row : Row.kind -> t -> Row.value -> Row.value
(** [project_row input_row_kind columns row] is [row], a row of kind
    [input_row_kind], cut down to [columns] in their order.

    Apply the first two arguments once and reuse the result for every row: the
    partial application looks each column up, so each row then costs only
    [List.length columns] array indexes.

    Pre: as for {!result_kind}, every reference in [columns] resolves uniquely
    against [input_row_kind]. *)
