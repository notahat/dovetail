(** A way to find a table's rows by the values of some of their attributes,
    without reading the others.

    An index sorts a table's rows by its attributes, in order. That puts rows
    with the same values for the first few attributes next to each other, so it
    can find them from those values alone. An index on [tenant] and then
    [number] can find a tenant's rows, but not the rows with one number. An
    {!Attribute_range} says which rows to find.

    A table's key comes with an index, and [index] makes others. They're used in
    the same way, except where a function here says they differ. A caller asks
    about the difference it cares about, such as whether an index can find
    limits, and not whether the index is the key's. The exception is choosing
    how to run a join, which has stricter rules for the others, as the planner's
    [Join_choice] explains.

    This says what an index can do, not where it's stored, which is storage's
    [Table]. {!Table_declaration.indexes} gives the indexes a table has. *)

type t = {
  attribute_names : string list;
      (** The bare names of the attributes it sorts by, in order. There's at
          least one. *)
  is_for_key : bool;
      (** Whether it's the index that comes with the table's key. *)
}

val holds_rows : t -> bool
(** [holds_rows index] is whether [index]'s entries are the table's rows, as a
    key's index's are. Otherwise each entry only says which row it's for, and
    finding the row takes a second read. *)

val reads_per_match : t -> int
(** [reads_per_match index] is how many reads it takes to find each row that
    matches a search of [index]: one if [index] holds the rows, or else one of
    the index's entry and one of the row. Reading a row in a full scan takes
    one, so this says when an index is worth using.

    Timings agree. In a table of 200,000 rows, reading a row in a scan took
    about 430 ns, and finding one through an index that doesn't hold the rows
    took about 800. *)

val can_find_limits : t -> bool
(** [can_find_limits index] is whether [index] can find the rows with a value
    above or below some limit, as in [id > 100], as well as those with a given
    value. Currently, only a key's index can. *)

val is_whole_key : t -> string list -> bool
(** [is_whole_key index names] is whether [names] are the whole of the table's
    key, and [index] is the one that comes with it. If so, a value for each of
    them finds at most one row, because a key's values never repeat, and storage
    can look the row up by them.

    Pre: [names] are the first of the index's attributes, in order. *)
