(** The unified pipeline-payload carrier.

    A [Term.t] is the rung-aware union of everything that flows through a pipe
    or falls out the end of one. The evaluator's continuation receives a
    [Term.t]; the REPL's printers dispatch on its arms.

    The type covers the three rungs the language exposes, scalar, row and
    relation, on both faces: a [_value] arm for a runtime value and a [_kind]
    arm for the static shape that classifies such a value. The [`Set] / [`Bag]
    phantom on [Relation_value] is the same multiplicity tag {!Relation.t}
    carries; the other arms have no multiplicity to classify, so the tag is
    unconstrained when those arms are in use. *)

type 'tag t =
  | Scalar_value of Scalar.value
      (** A single value: an [Int64], [String], or [Bool] payload produced by a
          scalar-source pipeline. *)
  | Scalar_kind of Scalar.kind
      (** A scalar kind: the static type that classifies a scalar value. *)
  | Row_value of Row.t
      (** A row's value, paired with the {!Row.kind} that describes its shape so
          the row can be printed without separate plumbing. *)
  | Row_kind of Row.kind
      (** A row's kind: the ordered attribute declarations that classify a row
          value. *)
  | Relation_value of 'tag Relation.t
      (** A relation's value: a kind-tagged stream of rows, produced by ordinary
          pipeline evaluation. *)
  | Relation_kind of Relation.kind
      (** A relation's kind: the shape-and-refinements descriptor a pipeline
          produces when it yields a type rather than rows. *)
  constraint 'tag = [< `Set | `Bag ]

(** The static shape of a term: what a plan will hand its continuation, known
    without running it. Each arm describes the matching arms of {!t}. A [_kind]
    term is itself a value, whose kind is [Kind] of the kind it describes:
    [Term.Relation_kind k] has kind [Kind (Relation k)]. *)
type kind =
  | Scalar of Scalar.kind  (** Describes a [Scalar_value]. *)
  | Row of Row.kind  (** Describes a [Row_value]. *)
  | Relation of Relation.kind  (** Describes a [Relation_value]. *)
  | Kind of kind
      (** Describes a [_kind] term, holding the kind that term carries. *)
