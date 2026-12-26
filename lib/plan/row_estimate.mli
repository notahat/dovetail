(** Roughly how many rows a plan reads, and how many it gives.

    {!Join_choice} compares these to choose how to run a join. They're guesses,
    so a plan must never rely on one to give the right rows.

    How many rows a table has is exact, because storage keeps count. But nothing
    is known about most values in them, so the rest is guessed. {!Access_path}
    can find out how many rows an index finds, but doesn't pass that on to here.
    The guesses are:

    - an equality keeps one row in a hundred;
    - any other condition keeps one row in ten;
    - an index scan reads a third of the table, whichever index it uses;
    - a hash join gives as many rows as its larger side does;
    - when a join looks rows up by the start of a key, or through an index made
      with [index], such as finding the items of each order, it finds as many
      items as there are for each order in the table. That's the real average,
      but some orders can have far more than others.

    The first three lean towards the mistake that costs less. If a join wrongly
    looks rows up, it usually takes up to about twice as long as a hash join. If
    it wrongly reads a side in full, it can take any number of times as long as
    looking up the few rows it needed. So the guesses are low for the rows a
    side gives, since each one is looked up, and high for the rows that reading
    a side takes.

    Some work isn't counted, so {!Join_choice} has to allow for it: the pairs of
    rows a join considers, and the rows that subqueries read. The estimate also
    takes every row to be wanted, though a query may stop early. *)

type t = {
  rows_read : float;
      (** How many rows are read from tables. A row looked up by key counts the
          same as one scanned, because they take about as long as each other in
          a join: a hash join also has to put each row it reads in memory. A row
          that a join finds through an index made with [index] counts as two. *)
  rows_given : float;  (** How many rows come out. *)
}

val of_plan : find_table:(string -> Table_summary.t option) -> Physical.t -> t
(** [of_plan ~find_table plan] estimates the rows that [plan] reads and gives,
    if every row is wanted.

    Raises [Invalid_argument] if [find_table] doesn't know a table that [plan]
    reads.

    Pre: [plan] gives a relation or a row. A [Lookup_join] in it that uses only
    the start of a key, or an index made with [index], is one that
    {!Join_choice} would make. *)
