(** Roughly how many rows a plan reads, and how many it gives.

    {!Join_choice} compares these to choose how to run a join. They're guesses,
    so a plan must never rely on one to give the right rows.

    How many rows a table has is exact, because storage keeps count. But nothing
    is known about the values in them, so there are two guesses, whatever the
    conditions are:

    - each condition keeps one row in ten;
    - a range of a table's key takes reading a third of the table.

    Both lean towards the mistake that costs less. If a join wrongly looks rows
    up by key, it takes up to about twice as long as a hash join. If it wrongly
    reads a side in full, it can take any number of times as long as looking up
    the few rows it needed. So the guess is low for the rows a side gives, since
    each one is looked up, and high for the rows that reading a side takes. *)

type t = {
  rows_read : float;
      (** How many rows are read from tables. A row looked up by key counts the
          same as one scanned, because they take about as long as each other in
          a join: a hash join also has to put each row it reads in memory. *)
  rows_given : float;  (** How many rows come out. *)
}

val of_plan : find_row_count:(string -> int option) -> Physical.t -> t
(** [of_plan ~find_row_count plan] estimates the rows that [plan] reads and
    gives. The rows that [plan]'s subqueries read aren't counted.

    [find_row_count] gives how many rows a table has. Raises [Invalid_argument]
    if it doesn't know a table that [plan] reads.

    Pre: [plan] gives a relation or a row. *)
