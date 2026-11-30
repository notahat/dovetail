(** Counts of the work done while running a plan.

    The counts show how much work a plan does, even on tables too small for
    timings to say much. A caller makes a fresh {!t} for each query and passes
    it to {!Eval.eval_read} or {!Eval.eval_write}, which add to it as the plan
    runs, including in subqueries.

    Rows are read lazily, so the counts are only complete once the plan's result
    has been consumed.

    Only reads of a table's rows on behalf of the plan count. Reading the
    catalog doesn't, and neither does checking for a duplicate key during a
    write. *)

type t = private {
  mutable rows_scanned : int;
      (** Rows read from a table's cursor, counted as they are read. *)
  mutable key_lookups : int;
      (** Lookups by primary key, whether or not they find a row. *)
}

val create : unit -> t
(** [create ()] is a new set of counts, all zero. *)

val record_scanned_row : t -> unit
(** [record_scanned_row work_counts] adds one to [rows_scanned]. *)

val record_key_lookup : t -> unit
(** [record_key_lookup work_counts] adds one to [key_lookups]. *)
