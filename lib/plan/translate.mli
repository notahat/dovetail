(** Logical-to-physical translation.

    This module walks a logical plan and picks a physical operator for each
    logical one. Most map one-for-one, such as a {!Logical.Scan} to a
    {!Physical.Full_scan}. The rest are rewrites, which recognise a shape of
    plan that has a faster way to run. {!Access_path} chooses how to read a
    table, and {!Join_choice} how to run a join. This module puts any conditions
    they didn't use in a [Filter] above.

    The rewrites only match particular shapes. {!Simplify} runs first, so that
    more of the plan has them. *)

open Dovetail_core

val translate :
  find_table:(string -> Table_summary.t option) -> Logical.t -> Physical.t
(** [translate ~find_table plan] is a physical plan that gives the same result
    as [plan].

    A restrict over a scan becomes what {!Access_path} makes of it, and
    otherwise a [Filter] over a [Full_scan]. A restrict over a cross product
    becomes a join: the one {!Join_choice} picks, or a [Nested_loop_join] if it
    finds no equality between the sides.

    Each subquery is marked with how often it needs to run. It's [Once] unless
    one of its outer references, as {!Outer_references} finds them, names the
    row its expression is evaluated against: a filter's input row, a join's
    combined row, or a key lookup's row. Then it's [Once_per_row]. A subquery in
    a whole query that is an expression is evaluated outside any row, so it's
    always [Once].

    [find_table] tells it about the tables in [plan]. Choosing how to read one
    can search its indexes, so translating can take longer the more rows a table
    has. If [find_table] doesn't know a table, that usually just stops the
    rewrites. But a subquery with outer references, or a join whose condition
    has an equality between two attributes, needs the tables involved, so
    [translate] then raises [Invalid_argument].

    Pre: [plan] has passed {!Typecheck}. Translation validates nothing. *)
