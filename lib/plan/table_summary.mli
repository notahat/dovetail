(** What planning knows about a stored table: how it's declared, how many rows
    it has, and which of its indexes takes the fewest reads to search.

    The planning library can't see storage, so whoever plans a query gives it a
    function that finds a table's summary by name. For stored tables, that's
    execution's [Stored_table_summary.find]. Planning never reads a table's
    rows, so all it knows about the values in them is what searching the indexes
    tells it. *)

open Dovetail_core

type t = {
  declaration : Table_declaration.t;
  row_count : int Lazy.t;
      (** Counted only if it's needed, since many queries are planned without
          it. *)
  find_index_with_fewest_reads :
    limit:int ->
    (Index.t * Attribute_range.t) list ->
    (Index.t * Attribute_range.t) option;
      (** [find_index_with_fewest_reads ~limit candidates] is the candidate that
          takes the fewest reads to find the rows in its range through its
          index, as {!Index.reads_per_match} counts them. The first in the list
          wins a tie. It's [None] if they all take more than [limit] reads. This
          walks through the indexes' entries, so it takes longer the more reads
          the best candidate needs.

          Pre: each index is one of the table's, and each range is one that it
          can find. *)
}
