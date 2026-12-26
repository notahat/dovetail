(** A stored table: its catalog entry, and the subDBs that hold its rows and
    indexes.

    A table lives in three places in storage:

    - its declaration, in the catalog, which is one subDB, named [catalog],
      mapping every table name to its declaration;
    - its rows, in a subDB of their own, named [table:<table_name>] and keyed by
      encoded key, which makes it the key's index too;
    - its other indexes, each in a subDB of its own, named
      [index:<table_name>:<attribute_name>], with an entry for each row, as
      {!Index_codec} describes.

    Those names are part of the stored format: changing them needs a new version
    in {!Format_version}. This module is the only code that reads or writes any
    of them, so they always agree: every table has a rows subDB, every attribute
    its declaration says is indexed has an index subDB, and every row has an
    entry in each. Callers deal in tables and rows rather than in subDB names,
    byte encodings and map handles. {!list_names} and {!catalog_schema} answer
    questions about tables as a whole from the catalog, without touching any
    rows.

    A {!t} is a handle found inside a transaction and is valid only inside that
    transaction. It holds the table's declaration as the catalog had it when the
    handle was found.

    Out of scope: user-facing errors. A caller that needs "unknown table" in its
    own words checks {!find} first.

    A table's key is one or more attributes, and currently none of them can be
    optional, since {!Row_codec} can't encode a missing value in a key.

    Declarations and row values are stored with [Marshal], which is accepted for
    now. Two consequences follow:

    - The on-disk bytes are tied to the OCaml version that wrote them. An
      environment written by one compiler is not guaranteed to read back under
      another.
    - A change to the shape of {!Table_declaration.t}, or anything it
      transitively reaches, can make the environments already on disk
      unreadable. {!Format_version} says when that needs a new version, so that
      those environments are rejected rather than misread. There is no migration
      path; the working assumption is that the catalog format is replaced
      wholesale once a hand-rolled encoding lands.

    This module doesn't check the version itself. *)

open Dovetail_core

type t
(** A handle on one stored table. *)

val find :
  Engine.environment ->
  [> `Read ] Engine.transaction ->
  table_name:string ->
  t option
(** [find environment transaction ~table_name] returns the table named
    [table_name], or [None] when the catalog has no such table. Raises [Failure]
    when the catalog has the table but the subDB for its rows or one of its
    indexes is missing, which means storage has been corrupted. *)

val declaration : t -> Table_declaration.t
(** [declaration table] is the table's declaration, as recorded in the catalog.
*)

val kind : t -> Relation.kind
(** [kind table] is the table's kind, from its {!declaration}. *)

val find_row_count :
  Engine.environment ->
  [> `Read ] Engine.transaction ->
  table_name:string ->
  int option
(** [find_row_count environment transaction ~table_name] returns how many rows
    the table named [table_name] has, or [None] when the catalog has no such
    table. It reads a count that LMDB keeps, not the rows, so it takes the same
    short time for a table of any size. *)

val list_names :
  Engine.environment -> [> `Read ] Engine.transaction -> string list
(** [list_names environment transaction] returns the name of every table, in
    byte-sorted order. Empty when no table has ever been created. *)

val catalog_schema :
  Engine.environment -> [> `Read ] Engine.transaction -> Schema.t
(** [catalog_schema environment transaction] pairs every table's name with its
    declaration, in the same order as {!list_names}. This is the catalog
    snapshot the typechecker checks plans against. *)

val with_rows :
  t -> [> `Read ] Engine.transaction -> (Row.value Seq.t -> 'a) -> 'a
(** [with_rows table transaction continue] opens a cursor over [table]'s rows
    and hands [continue] a sequence of them in key order, decoded as they are
    pulled. The sequence is one-shot and valid only while [continue] runs; the
    cursor closes when [continue] returns or raises. *)

val with_rows_in_range :
  t ->
  [> `Read ] Engine.transaction ->
  Index.t ->
  Attribute_range.t ->
  (Row.value Seq.t -> 'a) ->
  'a
(** [with_rows_in_range table transaction index range continue] is {!with_rows},
    but gives only the rows in [range], and finds them through [index] instead
    of reading the others. A value of [None] in the range finds the rows where
    it's missing. The rows come in the order of the index's attributes, and
    those with the same values in key order. But an index that doesn't hold the
    rows can give ones whose keys are very long in another order.

    Pre: [range]'s values are of the kinds of their attributes, as typechecking
    a plan guarantees. Raises [Invalid_argument] if [table] doesn't have
    [index], if [range]'s attributes aren't the first of the index's, in order,
    or if one of its values is [None] and the attribute isn't optional. Also
    raises it if [index] doesn't hold the rows and [range] is anything but one
    value, which is all that such an index can currently find. *)

val find_index_with_fewest_reads :
  t ->
  [> `Read ] Engine.transaction ->
  limit:int ->
  (Index.t * Attribute_range.t) list ->
  (Index.t * Attribute_range.t) option
(** [find_index_with_fewest_reads table transaction ~limit candidates] is the
    candidate that takes the fewest reads to find the rows in its range through
    its index, as {!Index.reads_per_match} counts them. The first in the list
    wins a tie. Returns [None] if they all take more than [limit] reads.

    This walks through the indexes' entries side by side, and stops when the
    first runs out or the limit is reached. So the time it takes depends on the
    best candidate, however many rows the others find. Counting an entry takes
    much less time than reading a row.

    Pre: each candidate is as for {!with_rows_in_range}, which says when this
    raises [Invalid_argument]. *)

val lookup :
  t -> [> `Read ] Engine.transaction -> Scalar.value list -> Row.value option
(** [lookup table transaction key_values] returns the row whose key is
    [key_values], or [None] when there is no such row.

    Pre: [key_values] has a value for each attribute of the table's key, in
    declared order and of its kind, as typechecking and translating a plan
    guarantee. Raises [Invalid_argument] for the wrong number of values, but
    doesn't check their order or kinds. *)

val create :
  Engine.environment ->
  [ `Read | `Write ] Engine.transaction ->
  table_name:string ->
  Table_declaration.t ->
  t
(** [create environment transaction ~table_name declaration] records a new,
    empty table named [table_name] declared by [declaration] and returns a
    handle on it. The rows subDB is created before the catalog entry, so a
    failure in between aborts the enclosing write transaction with neither half
    written.

    Pre: [declaration]'s [indexed_attributes] is empty. {!create_index} adds to
    them.

    Raises [Invalid_argument] if the catalog already has [table_name] (a caller
    that wants its own error for that checks {!find} first), or if its kind has
    no key or has an optional attribute in it. Either way nothing is written. *)

val create_index :
  Engine.environment ->
  [ `Read | `Write ] Engine.transaction ->
  table_name:string ->
  attribute_name:string ->
  unit
(** [create_index environment transaction ~table_name ~attribute_name] makes an
    index on the attribute, with an entry for every row already in the table,
    and adds it to the table's declaration. From then on, {!insert} keeps it up
    to date. Any handle on the table found earlier in the transaction must not
    be used afterwards, since rows inserted with it would be missing from the
    index.

    Raises [Invalid_argument] if there's no such table or attribute, or if the
    attribute already has an index made this way. A caller that wants its own
    error for those checks first. *)

val insert :
  t ->
  [ `Read | `Write ] Engine.transaction ->
  Row.value ->
  (unit, [ `Duplicate_key | `Key_too_long ]) result
(** [insert table transaction row] stores [row], which must be in the table's
    attribute order. Returns [Error `Duplicate_key], and leaves the table
    unchanged, when a row with the same key is already stored, and
    [Error `Key_too_long] when the row's key, once encoded, is longer than
    {!Engine.max_key_length}. Raises [Invalid_argument] if [row] has a different
    number of values from the table's attributes. The values' kinds aren't
    checked: [Plan.Typecheck] has done that before any insert runs.

    A stored row also gets an entry in each of the table's indexes. No value is
    too long for one.

    A key that's too long isn't stored as a hash instead, because rows would
    then no longer be in key order. *)

val drop :
  Engine.environment ->
  [ `Read | `Write ] Engine.transaction ->
  table_name:string ->
  unit
(** [drop environment transaction ~table_name] removes the table named
    [table_name], all its rows and its indexes. Any handle on it found earlier
    in the transaction must not be used afterwards.

    Raises [Invalid_argument] if the catalog has no [table_name]; a caller that
    wants its own error for that checks {!find} first. *)
