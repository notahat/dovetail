(** Roughly how many rows a plan reads, and how many it gives.

    {!Join_choice} compares these to choose how to run a join. They're guesses,
    so a plan must never rely on one to give the right rows.

    How many rows a table has is exact, because storage keeps count. But nothing
    is known about the values in them, so the rest is guessed:

    - an equality keeps one row in a hundred;
    - any other condition keeps one row in ten;
    - a range of a table's key takes reading a third of the table;
    - a hash join gives as many rows as its larger side does;
    - a lookup by the start of a table's key finds one row in a hundred for each
      attribute it uses.

    There's a better guess for a lookup that uses the whole key of another
    table, such as finding the items of each order by [order_id]. Each item
    belongs to at most one order, so an order has as many items as there are
    items for each order in the table, on average. Some orders can have far more
    than others, though.

    The first three of the list lean towards the mistake that costs less. If a
    join wrongly looks rows up by key, it takes up to about twice as long as a
    hash join. If it wrongly reads a side in full, it can take any number of
    times as long as looking up the few rows it needed. So the guesses are low
    for the rows a side gives, since each one is looked up, and high for the
    rows that reading a side takes.

    Some work isn't counted, so {!Join_choice} has to allow for it: the pairs of
    rows a join considers, and the rows that subqueries read. The estimate also
    takes every row to be wanted, though a query may stop early. *)

open Dovetail_core

type t = {
  rows_read : float;
      (** How many rows are read from tables. A row looked up by key counts the
          same as one scanned, because they take about as long as each other in
          a join: a hash join also has to put each row it reads in memory. *)
  rows_given : float;  (** How many rows come out. *)
}

val of_plan :
  find_table_kind:(string -> Relation.kind option) ->
  find_row_count:(string -> int option) ->
  Physical.t ->
  t
(** [of_plan ~find_table_kind ~find_row_count plan] estimates the rows that
    [plan] reads and gives, if every row is wanted.

    [find_table_kind] gives a table's kind, and [find_row_count] how many rows
    it has. Raises [Invalid_argument] if [find_row_count] doesn't know a table
    that [plan] reads.

    Pre: [plan] gives a relation or a row. *)
