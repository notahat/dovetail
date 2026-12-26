(** Everything that declares a table: the type of relation it holds, plus what
    only a table has.

    A relation is a value, described in full by its {!Relation.kind}. A table is
    a named place that holds a relation, and has settings a relation can't have,
    such as an attribute it generates, or its indexes. Keeping those here rather
    than in the kind means a query over a table carries nothing about them, and
    [type] doesn't show them. [docs/standards/data-model.md] has the reasoning.

    The declaration says which attribute is generated, not how: the attribute's
    kind decides that. A [Uuid] gets a version 7 UUID, and a kind generated in
    another way, such as an [Int64] that counts up, would need no new setting.
    The attribute needn't be the key. There's at most one only because nothing
    has needed more.

    The declaration doesn't hold the table's name: {!Schema} and storage's
    catalog pair each name with its declaration. *)

type t = {
  kind : Relation.kind;
      (** The kind of relation the table holds, its key included. *)
  generated_attribute : string option;
      (** The bare name of the attribute whose value the table generates for a
          new row that doesn't give one, or [None] if it generates nothing. A
          bare name is enough, since a table's attributes never share one. Pre:
          it names one of [kind]'s attributes, of kind [Uuid]. *)
  indexed_attributes : string list;
      (** The bare names of the attributes with an index made by [index], in the
          order they were made. {!indexes} gives these and the key's. Pre: each
          names one of [kind]'s attributes, and appears once. *)
}
(** Storage saves declarations, so changing this type, or any type it contains,
    needs a new version in storage's [Format_version]. *)

val key_index : t -> Index.t
(** [key_index declaration] is the index that comes with the table's key.

    Pre: the declaration's kind has a key, as every stored table's does. *)

val indexes : t -> Index.t list
(** [indexes declaration] is every index the table has: its key's first, and
    then the others in the order they were made.

    Pre: as for {!key_index}. *)
