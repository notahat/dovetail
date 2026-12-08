(** Projection sublanguage shared by logical and physical plans.

    A projection is an ordered list of input attributes to keep, each with an
    optional new name. {!Physical.Project} carries a [Projection.t]; attributes
    are referred to by name (and optional qualifier) so the plan stays
    human-readable for debugging. Mapping references to row positions is an
    executor concern, handled by {!project_row}.

    {!Logical.Project} carries a list of {!entry} instead, which can also ask
    for every attribute with a qualifier, as SQL's [users.*] does. Which
    attributes that means depends on the input's kind, which lowering doesn't
    know, so the entries stay unexpanded in the logical plan. {!expand} turns
    them into a [Projection.t] once the input's kind is known: typecheck and
    {!Plan_kind} expand to check them, and {!Translate} expands to build the
    physical plan, so the physical plan only ever holds single attributes. *)

open Dovetail_core

type item = {
  reference : Row.attribute_reference;  (** The input attribute to keep. *)
  new_name : string option;
      (** The name the attribute takes in the result, or [None] to keep its own.
          A renamed attribute keeps its qualifier. *)
}
(** One attribute of a projection. *)

type t = item list
(** The ordered list of attributes to project. Order is preserved in the output
    row kind and rows. *)

(** One entry of a logical projection. *)
type entry =
  | Item of item  (** One attribute, as a physical projection holds. *)
  | Every_attribute_of of string
      (** [Every_attribute_of qualifier] is every attribute of the input with
          [qualifier], in the input's order, each keeping its name. *)

val of_references : Row.attribute_reference list -> t
(** [of_references references] projects [references] in order, each keeping its
    own name. *)

val entries_of_references : Row.attribute_reference list -> entry list
(** [entries_of_references references] is {!of_references} as a logical
    projection's entries. *)

val expand : Row.kind -> entry list -> t
(** [expand input_row_kind entries] is [entries] with each
    [Every_attribute_of qualifier] replaced by an item for each attribute of
    [input_row_kind] with that qualifier, in order. A qualifier no attribute has
    expands to nothing; {!unmatched_qualifiers} finds those. *)

val unmatched_qualifiers : Row.kind -> entry list -> string list
(** [unmatched_qualifiers input_row_kind entries] is the qualifier of each
    [Every_attribute_of] entry that no attribute of [input_row_kind] has, in
    order. *)

val references : t -> Row.attribute_reference list
(** [references projection] is the input attribute each item of [projection]
    refers to, in order. *)

val format : Format.formatter -> t -> unit
(** [format formatter projection] writes [projection] as a comma-separated list
    of attribute references in their source-like form (bare [name] or qualified
    [qualifier.name]), each followed by [as new_name] when renamed. The empty
    projection renders as the empty string. Intended for EXPLAIN-style debug
    printing -- {!Physical.format} renders a [Project] operator's [attributes]
    parameter through this function. *)

val format_entries : Format.formatter -> entry list -> unit
(** [format_entries formatter entries] writes [entries] as {!format} does, with
    [Every_attribute_of qualifier] written [qualifier.*]. *)

val result_kind : Relation.kind -> t -> Relation.kind
(** [result_kind input_kind attributes] is the kind of projecting [attributes]
    from a relation of kind [input_kind].

    Its [row_kind] is in the order requested by [attributes], each attribute
    carrying the kind and qualifier it had in [input_kind] and its new name, if
    any. It keeps the input's key when every key attribute is among
    [attributes], since the projected rows are then still unique on it, and has
    no key otherwise. A kept key names each key attribute as the result does,
    using the first occurrence when an attribute is projected more than once.

    Pre: every reference in [attributes] resolves uniquely against [input_kind].
    {!Plan.Typecheck} checks this, and also rejects a result that repeats an
    attribute; [result_kind] fails with [assert false] if a reference doesn't
    resolve. *)

val project_row : Row.kind -> t -> Row.value -> Row.value
(** [project_row input_row_kind attributes row] is [row], a row of kind
    [input_row_kind], cut down to [attributes] in their order.

    Apply the first two arguments once and reuse the result for every row: the
    partial application looks each attribute up, so each row then costs only
    [List.length attributes] array indexes.

    Pre: as for {!result_kind}, every reference in [attributes] resolves
    uniquely against [input_row_kind]. *)
