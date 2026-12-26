(** Counts of the work done while running a plan.

    The counts show how much work a plan does, even on tables too small for
    timings to say much. A caller makes a fresh {!t} for each query and passes
    it to {!Eval.eval_read} or {!Eval.eval_write}, which add to it as the plan
    runs, including in subqueries.

    Rows are read lazily, so the counts are only complete once the plan's result
    has been consumed.

    Reads alone don't show the cost of a nested loop, which reads each input
    once but compares every pair of rows, so pairs are counted too.

    Only reads of a table's rows on behalf of the plan count as reads. Reading
    the catalog doesn't, and neither does checking for a duplicate key during a
    write. Searching indexes to choose a plan doesn't either, because it's done
    before the plan runs. *)

type t = private {
  mutable rows_scanned : int;
      (** Rows read from a table's cursor, counted as they are read. *)
  mutable key_lookups : int;
      (** Lookups by key, whether or not they find a row. A join that looks rows
          up adds one for each search of an index.

          A row found through an index adds one too, if the index doesn't hold
          the rows, because the row is then looked up by its key. If the index
          does hold them, the row counts as scanned instead. But a search for a
          whole key is one lookup in all, with nothing more for the row. *)
  mutable row_pairs : int;
      (** Pairs of rows a join or cross product considers, whether or not the
          join keeps them. A nested loop join considers every pair. A hash join
          considers only the pairs whose keys are equal, so its count can be
          compared directly with the nested loop it replaces. *)
}

val create : unit -> t
(** [create ()] is a new set of counts, all zero. *)

val record_scanned_row : t -> unit
(** [record_scanned_row work_counts] adds one to [rows_scanned]. *)

val record_key_lookup : t -> unit
(** [record_key_lookup work_counts] adds one to [key_lookups]. *)

val record_row_pair : t -> unit
(** [record_row_pair work_counts] adds one to [row_pairs]. *)

val format : Format.formatter -> t -> unit
(** [format formatter work_counts] writes the counts on one line, with no line
    break, as in [rows scanned: 5, key lookups: 0, row pairs: 0]. *)
