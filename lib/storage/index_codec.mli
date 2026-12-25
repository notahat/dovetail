(** Encoding the entries of an index on one attribute.

    An index has an entry for each row of its table, so that the rows with a
    given value can be found without reading the others. An entry is a pair of
    byte strings, stored in LMDB as a key and its value:

    - the row's value for the indexed attribute and then the row's key, which
      puts the entries for one value next to each other, in key order;
    - the row's key again, whole, for looking the row up in its table.

    LMDB limits the length of the first part, and an index must never be the
    reason that a row can't be stored. So a long value or a long key is cut
    short there, and ends with a hash of the whole of it. The hash keeps apart
    the entries of two rows whose keys start the same. Without it, one entry
    would overwrite the other, and the index would lose a row.

    So the entries found for a long value could, in principle, include another
    value's. Whoever reads a row through an index must check the row's value.
    Entries whose values are cut short, and start the same, aren't in order of
    value.

    This module only makes bytes. Changing them needs a new version in
    {!Format_version}. *)

open Dovetail_core

val encode_entry :
  Scalar.kind -> Scalar.value -> key_bytes:string -> string * string
(** [encode_entry kind value ~key_bytes] is the entry for a row that has [value]
    for the indexed attribute, whose kind is [kind], and whose key is
    [key_bytes], as {!Row_codec.encode_row} gives it. The pair is suitable for
    passing as [~key] and [~value] to {!Engine.put}, however long [value] and
    [key_bytes] are.

    Raises [Invalid_argument] if [value] is [None] and [kind] isn't optional. *)

val encode_range : Scalar.kind -> Scalar.value -> Row_codec.byte_range
(** [encode_range kind value] is where to start and stop reading the index, to
    get the entries of every row that has [value] for the indexed attribute,
    whose kind is [kind]. [None] finds the rows whose value is missing.

    Raises [Invalid_argument] if [value] is [None] and [kind] isn't optional. *)
